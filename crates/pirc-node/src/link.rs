//! The node link: one outbound WebSocket to the gateway's `/node/connect`
//! (`node/runtime.ts` `connect`, the link half of `startNode`).
//!
//! Layout: [`LinkSender`], what every module sends frames with, is
//! implemented here. The client itself, [`run`], is owned by **core**.
//!
//! Hooks the client calls (each owned by the module named):
//!
//! | event | calls |
//! | --- | --- |
//! | socket open | send `register` (protocol, role, workspaces with roles), start the 15 s heartbeat (a `heartbeat` message and a WebSocket Ping; 45 s without any inbound frame drops the link) |
//! | `registered` | [`LinkSender::set_registered`], `agent_gateway.connect()` (runner), `mirror.connect(mirrors)` (panels), send `activity`, `models.set(models, inference)` |
//! | `models` | `models.set(models, inference)` |
//! | `model_delta`/`model_end`/`model_error` | `inference.receive(frame)` (runner) |
//! | `request` | `router.handle` in a task, then send `response` |
//! | `terminal_open`/`terminal_input`/`terminal_close` | `streams.open`/`input`/`close` (panels) |
//! | `agent_response` | `agent_gateway.receive(...)` (runner) |
//! | `registered` | also: the last round report of each session again |
//! | `memory_mirror_ack` | `mirror.receive(ledger_key, watermark)` (panels) |
//! | socket closed | [`LinkSender::close`], `agent_gateway.disconnect()`, `mirror.disconnect()`, `inference.disconnect()`, `streams.close_all()`; keep the last mode catalog in memory, reconnect in 3 s |
//!
//! Frames before `registered` are dropped; a frame that is not JSON closes
//! the socket with 1007 "invalid JSON"; one that does not parse as a
//! [`pirc_protocol::GatewayMessage`] is ignored; `registration_error` is
//! only logged.

use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::Duration;

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD;
use futures_util::{FutureExt, SinkExt, StreamExt};
use pirc_protocol::reader::{
    DIGEST_ANSWER_MAX_CHARS, DIGEST_FACT_MAX_CHARS, DIGEST_FACTS_MAX, DIGEST_LINKS_MAX,
    DIGEST_TITLE_MAX_CHARS, READER_LINK_MAX_CHARS,
};
use pirc_protocol::{
    GatewayMessage, HostReport, HttpMethod, INFERENCE_BUFFER_MAX_BYTES,
    INVALID_NODE_CREDENTIALS_CLOSE, NODE_FRAME_MAX_BYTES, NODE_PROTOCOL_VERSION, NodeHttpRequest,
    NodeHttpResponse, NodeMessage, PROTOCOL_MISMATCH_CLOSE, ReaderDigest, ReaderError,
    RegisteredWorkspace, Registration, SNAPSHOT_CHUNK_BYTES, SNAPSHOT_CHUNK_FIELD,
    SNAPSHOT_CHUNK_MAX_BYTES, SNAPSHOT_CHUNK_MAX_ENCODED_BYTES, SNAPSHOT_CHUNK_MAX_PARTS,
    SNAPSHOT_CHUNK_QUERY, SessionActivity, SessionRun, SnapshotChunkPart, TerminalKind,
    WorkspaceRole,
};
use serde_json::Value;
use tokio::sync::{Notify, mpsc, watch};
use tokio_tungstenite::Connector;
use tokio_tungstenite::connect_async_tls_with_config;
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::tungstenite::client::IntoClientRequest;
use tokio_tungstenite::tungstenite::http::{HeaderValue, StatusCode};
use tokio_tungstenite::tungstenite::protocol::frame::coding::CloseCode;
use tokio_tungstenite::tungstenite::protocol::{CloseFrame, WebSocketConfig};
use url::Url;

use crate::error::ApiError;
use crate::services::Node;
use crate::store::{RunStatus, Store};

/// Reconnect delay after the socket closes, whatever the reason (TS).
pub const RECONNECT_MS: u64 = 3_000;
/// How long one attempt to reach the gateway (TCP connect, TLS and the
/// WebSocket handshake together) may take. Without it a network that drops
/// packets leaves the attempt on the kernel's SYN retries (about two
/// minutes), so a node would reconnect late after the network returns.
pub const CONNECT_TIMEOUT_MS: u64 = 10_000;
/// The longest reconnect delay after the gateway rejected this node's
/// protocol version: the delay doubles with each rejection up to this.
pub const PROTOCOL_MISMATCH_RETRY_MAX_MS: u64 = 300_000;
/// `heartbeat` interval while the socket is open (the gateway drops a
/// node silent for 45 s).
pub const HEARTBEAT_MS: u64 = 15_000;
/// How often a connected node looks at the host Chromium again, so the
/// Gateway's About page follows an install or upgrade (P53) even when no
/// browser is used. The look is a `stat` of the executable: the version is
/// read again (`--version`) only when the file changed, or an unreadable one
/// has been left alone for a minute, so an hour costs a few syscalls.
pub const CHROMIUM_RECHECK_MS: u64 = 3_600_000;
/// How long the link may hear nothing from the gateway (no message, no
/// WebSocket Ping or Pong) before it counts as dead and is closed to
/// reconnect. Each heartbeat goes out with a WebSocket Ping and is answered
/// by a Pong (the library's own reply, which every gateway version gives)
/// and by a `heartbeat_ack`, so a healthy link is never quiet this long. It
/// equals the gateway's own limit for a silent node.
pub const LINK_IDLE_MS: u64 = 45_000;
/// Run and lease changes within this window go out as one `activity` frame.
pub const ACTIVITY_COALESCE_MS: u64 = 100;
/// How long the link waits for the gateway's answer to its own close frame
/// before dropping the socket. `ws` would wait 30 s, but the TS node ran on
/// Bun, whose client closed the connection right after the close frame (the
/// recorded reconnect after "invalid JSON" came well within the gateway's
/// 20 s); a short grace keeps the handshake for a gateway that answers.
pub const CLOSE_HANDSHAKE_MS: u64 = 1_000;
/// Browser live-view frames are skipped while this much is queued on the link.
pub const BROWSER_FRAME_BACKLOG_BYTES: usize = 4 * 1024 * 1024;
/// The isolated 413 answer to an unanswered oversized response.
const RESPONSE_TOO_LARGE_MESSAGE: &str = "Response exceeds the 16 MiB node frame limit";
/// The isolated 413 answer to an opted-in snapshot larger than the chunk bound.
const SNAPSHOT_TOO_LARGE_MESSAGE: &str = "Response exceeds the 80 MiB snapshot chunk limit";
const SNAPSHOT_PRESSURE_MESSAGE: &str = "Too many snapshot transfers in progress; try again";
/// Opted-in snapshot requests handled concurrently by this node.
const SNAPSHOT_CHUNK_MAX_ACTIVE: usize = 2;
/// Snapshot bytes in one part, unless the parts would be too many.
const SNAPSHOT_PART_BYTES: usize = 128 * 1024;

/// A node registers at most this many workspaces (the gateway refuses more).
pub const MAX_WORKSPACES: usize = 200;
/// A workspace registers at most this many roles, including the built-in
/// `general` role (the gateway refuses more). Enforced by the Node for
/// workspaces it creates and registers, not by standalone agent role loading.
pub const MAX_ROLES: usize = 100;

/// The actionable error when a workspace defines more than [`MAX_ROLES`]
/// roles. The built-in `general` role and node plus workspace roles count.
pub fn role_limit_error(dirs: &[pirc_agent::roles::RoleDir], count: usize) -> String {
    let places: Vec<&str> = dirs.iter().map(|dir| dir.dir.as_str()).collect();
    let places = if places.is_empty() {
        "the role directories".to_owned()
    } else {
        places.join(" or ")
    };
    format!(
        "Role limit exceeded: {count} roles are defined, but at most {MAX_ROLES} roles are \
         allowed per workspace (the built-in general role counts); remove role files from \
         {places} so at most {MAX_ROLES} remain"
    )
}

/// Why a workspace cannot be added at the node limit, and how to fix it.
pub fn workspace_limit_message(count: usize) -> String {
    format!(
        "Workspace limit reached: this node accepts at most {MAX_WORKSPACES} workspaces (it has \
         {count}). Remove one in the app, or stop the node and archive an existing one with `pirc-node archive \
         --archive <workspace-id> --apply` using the node's environment before adding another; \
         the archive tool preserves workspace IDs, sessions and files."
    )
}

/// Why an existing node state exceeds the workspace limit, and how to fix it.
pub fn workspace_state_limit_message(count: usize) -> String {
    format!(
        "Workspace limit exceeded: the node has {count} active workspaces, above the limit of \
         {MAX_WORKSPACES} workspaces per node. Stop the node and archive {} workspace(s) with \
         `pirc-node archive --archive <workspace-id> --apply` using the node's environment \
         before reconnecting; the archive tool preserves workspace IDs, sessions and files.",
        count.saturating_sub(MAX_WORKSPACES)
    )
}

/// Why PIRC_WORKSPACES cannot be persisted, and how to fix it.
pub fn workspace_config_limit_message(total: usize, saved: usize, configured_new: usize) -> String {
    let remediation = if saved > MAX_WORKSPACES {
        format!(
            "archive saved workspaces with `pirc-node archive --archive <workspace-id> --apply` \
             until at most {MAX_WORKSPACES} remain, and remove the {configured_new} new \
             PIRC_WORKSPACES entr{}",
            if configured_new == 1 { "y" } else { "ies" }
        )
    } else {
        format!(
            "remove at least {} new workspaces from PIRC_WORKSPACES or archive existing \
             workspaces with `pirc-node archive --archive <workspace-id> --apply`",
            total.saturating_sub(MAX_WORKSPACES)
        )
    };
    format!(
        "Workspace limit exceeded: the node state has {saved} active workspaces and \
         PIRC_WORKSPACES adds {configured_new} new path(s), giving {total}, above the limit of \
         {MAX_WORKSPACES} workspaces per node; stop the node and {remediation} before starting."
    )
}

/// Pause bulk producers early, leaving space for control traffic and
/// producers finishing a read. Chunk frames have their own limit.
pub const OUTBOUND_HIGH_WATER_BYTES: usize = 4 * 1024 * 1024;
const OUTBOUND_MAX_BYTES: usize = 2 * NODE_FRAME_MAX_BYTES;

/// Bytes the link may have queued before an update participant's message is
/// refused as `busy`: a few envelopes, never a backlog behind the node's
/// other traffic.
pub const UPDATER_BACKLOG_MAX_BYTES: usize = 4 * pirc_protocol::updater::ENVELOPE_MAX_BYTES;

/// What every module sends frames to the gateway with. Cheap to clone; the
/// frames of one sender keep their order.
///
/// Semantics of the TS socket: a frame is written only while a socket is
/// open; [`LinkSender::buffered_amount`] is `ws`'s `bufferedAmount` (bytes
/// queued but not yet written).
#[derive(Clone, Default)]
pub struct LinkSender {
    state: Arc<Mutex<LinkState>>,
    /// Wakes the producers waiting for room.
    room: Arc<Notify>,
    #[cfg(test)]
    throttled: Arc<Notify>,
}

#[derive(Default)]
struct LinkState {
    socket: Option<Socket>,
    registered: bool,
    /// The Gateway keeps this link for updater messages alone (the node
    /// protocols differ): the envelope version it answered with.
    update_only: Option<u64>,
    next_id: u64,
    /// Opted-in snapshot requests in progress, across reconnects.
    snapshot_requests: usize,
}

struct Socket {
    id: u64,
    frames: mpsc::UnboundedSender<String>,
    /// Each chunk frame with the number of ordinary frames queued before it.
    chunks: mpsc::UnboundedSender<(u64, String)>,
    frames_queued: AtomicU64,
    /// Ordinary (non-chunk) frame bytes queued and not yet written.
    buffered: Arc<AtomicUsize>,
    /// Chunk frame bytes queued and not yet written.
    chunk_queued: Arc<AtomicUsize>,
    /// Reserved or queued chunk-frame bytes until their frames are written.
    chunk_inflight: Arc<AtomicUsize>,
}

/// The frames one socket's writer sends, in order (core's writer task).
pub struct LinkQueue {
    pub id: u64,
    frames: mpsc::UnboundedReceiver<String>,
    chunks: mpsc::UnboundedReceiver<(u64, String)>,
    /// The next chunk frame, while ordinary frames queued before it remain.
    held_chunk: Option<(u64, String)>,
    frames_taken: u64,
    buffered: Arc<AtomicUsize>,
    chunk_queued: Arc<AtomicUsize>,
    chunk_inflight: Arc<AtomicUsize>,
    room: Arc<Notify>,
    current_chunk: AtomicBool,
    normal_streak: usize,
}

impl LinkQueue {
    /// The next frame to write; `None` once the socket was replaced or closed.
    /// Ordinary frames are preferred over waiting chunk frames, with a chunk
    /// allowed every 16 ordinary frames so a busy link cannot starve them.
    pub async fn recv(&mut self) -> Option<String> {
        let mut frames_done = false;
        let mut chunks_done = false;
        loop {
            if self.held_chunk.is_none() && !chunks_done {
                match self.chunks.try_recv() {
                    Ok(chunk) => self.held_chunk = Some(chunk),
                    Err(mpsc::error::TryRecvError::Disconnected) => chunks_done = true,
                    Err(mpsc::error::TryRecvError::Empty) => {}
                }
            }
            // A chunk never overtakes a frame queued before it: an event a
            // snapshot holds reaches the Gateway before the snapshot does.
            if self.normal_streak >= 16
                && let Some(chunk) = self.take_chunk()
            {
                return Some(chunk);
            }
            if !frames_done {
                match self.frames.try_recv() {
                    Ok(frame) => return Some(self.take_frame(frame)),
                    Err(mpsc::error::TryRecvError::Disconnected) => frames_done = true,
                    Err(mpsc::error::TryRecvError::Empty) => {}
                }
            }
            if let Some(chunk) = self.take_chunk() {
                return Some(chunk);
            }
            // A held chunk waits only for frames that are already queued.
            let waiting = self.held_chunk.is_some();
            if frames_done && (chunks_done || waiting) {
                return None;
            }
            tokio::select! {
                biased;
                frame = self.frames.recv(), if !frames_done => match frame {
                    Some(frame) => return Some(self.take_frame(frame)),
                    None => frames_done = true,
                },
                chunk = self.chunks.recv(), if !chunks_done && !waiting => match chunk {
                    Some(chunk) => self.held_chunk = Some(chunk),
                    None => chunks_done = true,
                },
            }
        }
    }

    fn take_frame(&mut self, frame: String) -> String {
        self.frames_taken += 1;
        self.normal_streak = self.normal_streak.saturating_add(1);
        self.current_chunk.store(false, Ordering::Release);
        frame
    }

    fn take_chunk(&mut self) -> Option<String> {
        let taken = self.frames_taken;
        let (_, frame) = self.held_chunk.take_if(|(before, _)| *before <= taken)?;
        self.normal_streak = 0;
        self.current_chunk.store(true, Ordering::Release);
        Some(frame)
    }

    /// `frame` (from [`LinkQueue::recv`]) has been written to the socket.
    pub fn written(&self, frame: &str) {
        if self.current_chunk.swap(false, Ordering::AcqRel) {
            self.chunk_queued.fetch_sub(frame.len(), Ordering::AcqRel);
            self.chunk_inflight.fetch_sub(frame.len(), Ordering::AcqRel);
        } else {
            let before = self.buffered.fetch_sub(frame.len(), Ordering::AcqRel);
            if before - frame.len() < OUTBOUND_HIGH_WATER_BYTES {
                self.room.notify_waiters();
            }
        }
    }
}

/// Releases the unsent and over-reserved part of one chunk batch even when
/// `send_response` is cancelled between parts.
struct ChunkReservation {
    link: LinkSender,
    link_id: u64,
    reserved: usize,
    queued: usize,
}

impl Drop for ChunkReservation {
    fn drop(&mut self) {
        let remaining = self.reserved.saturating_sub(self.queued);
        if remaining > 0 {
            self.link.release_chunk_reservation(self.link_id, remaining);
        }
    }
}

/// Admission for one opted-in snapshot request until its response finishes.
pub struct SnapshotRequest {
    link: LinkSender,
}

impl Drop for SnapshotRequest {
    fn drop(&mut self) {
        let mut state = self.link.lock();
        state.snapshot_requests = state.snapshot_requests.saturating_sub(1);
    }
}

impl LinkSender {
    pub fn new() -> Self {
        Self::default()
    }

    fn lock(&self) -> MutexGuard<'_, LinkState> {
        self.state
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    /// A new socket is open (core): it replaces any other, unregistered
    /// until [`LinkSender::set_registered`].
    pub fn open(&self) -> LinkQueue {
        let mut state = self.lock();
        state.next_id += 1;
        let (frames_tx, frames) = mpsc::unbounded_channel();
        let (chunks_tx, chunks) = mpsc::unbounded_channel();
        let buffered = Arc::new(AtomicUsize::new(0));
        let chunk_queued = Arc::new(AtomicUsize::new(0));
        let chunk_inflight = Arc::new(AtomicUsize::new(0));
        state.socket = Some(Socket {
            id: state.next_id,
            frames: frames_tx,
            chunks: chunks_tx,
            frames_queued: AtomicU64::new(0),
            buffered: buffered.clone(),
            chunk_queued: chunk_queued.clone(),
            chunk_inflight: chunk_inflight.clone(),
        });
        state.registered = false;
        state.update_only = None;
        self.room.notify_waiters();
        LinkQueue {
            id: state.next_id,
            frames,
            chunks,
            held_chunk: None,
            frames_taken: 0,
            buffered,
            chunk_queued,
            chunk_inflight,
            room: self.room.clone(),
            current_chunk: AtomicBool::new(false),
            normal_streak: 0,
        }
    }

    /// Reserve one of the limited concurrent snapshot requests on `link_id`.
    pub fn begin_snapshot_request(&self, link_id: u64) -> Option<SnapshotRequest> {
        let mut state = self.lock();
        if !state
            .socket
            .as_ref()
            .is_some_and(|socket| socket.id == link_id)
            || state.snapshot_requests >= SNAPSHOT_CHUNK_MAX_ACTIVE
        {
            return None;
        }
        state.snapshot_requests += 1;
        Some(SnapshotRequest { link: self.clone() })
    }

    /// The gateway answered `registered` on socket `id` (core).
    pub fn set_registered(&self, id: u64) {
        let mut state = self.lock();
        if state.socket.as_ref().is_some_and(|socket| socket.id == id) {
            state.registered = true;
        }
    }

    /// The Gateway answered `update_only` on socket `id`: the link carries
    /// updater messages and heartbeats, nothing else, until it closes.
    pub fn set_update_only(&self, id: u64, envelope: u64) {
        let mut state = self.lock();
        if state.socket.as_ref().is_some_and(|socket| socket.id == id) {
            state.update_only = Some(envelope);
        }
    }

    /// Whether the open link is update-only.
    pub fn is_update_only(&self) -> bool {
        let state = self.lock();
        state.update_only.is_some() && state.socket.is_some()
    }

    /// Socket `id` closed (core). False when another socket had already
    /// replaced it: its close is not the link's.
    pub fn close(&self, id: u64) -> bool {
        let mut state = self.lock();
        if !state.socket.as_ref().is_some_and(|socket| socket.id == id) {
            return false;
        }
        state.socket = None;
        state.registered = false;
        state.update_only = None;
        self.room.notify_waiters();
        true
    }

    pub fn is_registered(&self) -> bool {
        let state = self.lock();
        state.registered && state.socket.is_some()
    }

    /// Resolves once the open socket's backlog is under
    /// [`OUTBOUND_HIGH_WATER_BYTES`], or there is no socket. A producer of
    /// much output awaits this before reading more of it, so a slow link
    /// slows it down. The link's own loop must not wait here.
    pub async fn wait_for_room(&self) {
        loop {
            let mut notified = std::pin::pin!(self.room.notified());
            notified.as_mut().enable();
            let full = self.lock().socket.as_ref().is_some_and(|socket| {
                socket.buffered.load(Ordering::Acquire) >= OUTBOUND_HIGH_WATER_BYTES
            });
            if !full {
                return;
            }
            #[cfg(test)]
            self.throttled.notify_one();
            notified.await;
        }
    }

    #[cfg(test)]
    pub(crate) async fn wait_until_throttled(&self) {
        tokio::time::timeout(Duration::from_secs(15), self.throttled.notified())
            .await
            .expect("producer reached backpressure");
    }

    /// Bytes queued on the open socket and not yet written.
    pub fn buffered_amount(&self) -> usize {
        self.lock().socket.as_ref().map_or(0, |socket| {
            socket.buffered.load(Ordering::Acquire) + socket.chunk_queued.load(Ordering::Acquire)
        })
    }

    /// Chunk-frame bytes reserved or queued on the open socket until written.
    pub fn chunk_inflight_amount(&self) -> usize {
        self.lock()
            .socket
            .as_ref()
            .map_or(0, |socket| socket.chunk_inflight.load(Ordering::Acquire))
    }

    fn queue_frame(socket: &Socket, frame: String, chunk: bool) -> bool {
        let len = frame.len();
        if chunk {
            socket.chunk_queued.fetch_add(len, Ordering::AcqRel);
            let before = socket.frames_queued.load(Ordering::Acquire);
            if socket.chunks.send((before, frame)).is_err() {
                socket.chunk_queued.fetch_sub(len, Ordering::AcqRel);
                return false;
            }
        } else {
            // All enqueue operations hold the sender lock. A synchronous
            // producer (including the writer itself) must be able to fail
            // explicitly rather than wait for its own socket to drain.
            if socket.buffered.load(Ordering::Acquire).saturating_add(len) > OUTBOUND_MAX_BYTES {
                crate::log::warn_event("node_link_full", "outbound frame refused: link full")
                    .emit();
                return false;
            }
            socket.buffered.fetch_add(len, Ordering::AcqRel);
            if socket.frames.send(frame).is_err() {
                socket.buffered.fetch_sub(len, Ordering::AcqRel);
                return false;
            }
            socket.frames_queued.fetch_add(1, Ordering::AcqRel);
        }
        true
    }

    fn queue(socket: &Socket, frame: String) -> bool {
        Self::queue_frame(socket, frame, false)
    }

    /// `send`: written if a socket is open, registered or not (`register`,
    /// `heartbeat`, `response`, `event`, terminal frames); dropped
    /// otherwise. Returns whether it was queued. A `response` whose serialized
    /// frame would exceed [`NODE_FRAME_MAX_BYTES`] is replaced by a small 413
    /// error for that request, since the Gateway closes the whole link on an
    /// oversized frame. A request id too large for even that error frame drops
    /// the response rather than closing the link.
    pub fn send(&self, message: &NodeMessage) -> bool {
        let state = self.lock();
        let Some(socket) = &state.socket else {
            return false;
        };
        let encoded = frame(message);
        if let NodeMessage::Response { request_id, .. } = message
            && encoded.len() > NODE_FRAME_MAX_BYTES
        {
            let error = frame(&NodeMessage::Response {
                request_id: request_id.clone(),
                data: response_too_large(RESPONSE_TOO_LARGE_MESSAGE),
            });
            if error.len() > NODE_FRAME_MAX_BYTES {
                return false;
            }
            return Self::queue(socket, error);
        }
        Self::queue(socket, encoded)
    }

    /// Send the answer to one gateway request from `link_id`. A response from
    /// a disconnected or replaced link is dropped, never sent on its
    /// replacement. For the opted-in snapshot request an oversized answer is
    /// split into bounded [`SnapshotChunkPart`] frames on the same request id,
    /// one part at a time, reserving outbound bytes until written; every other
    /// oversized answer becomes the isolated 413. Pressure refuses only this
    /// request.
    pub async fn send_response(
        &self,
        link_id: u64,
        request_id: &str,
        data: &NodeHttpResponse,
        chunked: bool,
    ) -> bool {
        if !self.is_current_link(link_id) {
            return false;
        }
        let id_json = serde_json::to_string(request_id).expect("node frames serialize");
        let data_json = serde_json::to_string(data).expect("node frames serialize");
        // A large snapshot goes in small parts: on a slow link each passes in
        // about a second, and heartbeats go between them.
        let whole = !chunked || data_json.len() <= SNAPSHOT_PART_BYTES;
        if whole && response_frame_len(&id_json, &data_json) <= NODE_FRAME_MAX_BYTES {
            let frame = response_frame_from_parts(&id_json, &data_json);
            loop {
                let room = self.room.notified();
                {
                    let state = self.lock();
                    let Some(socket) = state.socket.as_ref().filter(|s| s.id == link_id) else {
                        return false;
                    };
                    // Competing responses may wake together. Check and
                    // enqueue under one lock, on the original link only.
                    if socket.buffered.load(Ordering::Acquire) < OUTBOUND_HIGH_WATER_BYTES {
                        return Self::queue(socket, frame);
                    }
                }
                room.await;
            }
        }
        if !chunked {
            return self.send_error_on_link(
                link_id,
                request_id,
                413,
                "payload_too_large",
                RESPONSE_TOO_LARGE_MESSAGE,
            );
        }
        let Some(count) = snapshot_chunk_count(data_json.len()) else {
            return self.send_error_on_link(
                link_id,
                request_id,
                413,
                "payload_too_large",
                SNAPSHOT_TOO_LARGE_MESSAGE,
            );
        };
        let reserve = snapshot_batch_bytes(&id_json, data_json.len(), count);
        if reserve > SNAPSHOT_CHUNK_MAX_ENCODED_BYTES {
            return self.send_error_on_link(
                link_id,
                request_id,
                413,
                "payload_too_large",
                RESPONSE_TOO_LARGE_MESSAGE,
            );
        }
        let reserved = {
            let state = self.lock();
            let Some(socket) = &state.socket else {
                return false;
            };
            if socket.id != link_id {
                return false;
            }
            atomic_add_bounded(
                &socket.chunk_inflight,
                reserve,
                SNAPSHOT_CHUNK_MAX_ENCODED_BYTES,
            )
        };
        if !reserved {
            return self.send_error_on_link(
                link_id,
                request_id,
                429,
                "too_many_requests",
                SNAPSHOT_PRESSURE_MESSAGE,
            );
        }
        let mut reservation = ChunkReservation {
            link: self.clone(),
            link_id,
            reserved: reserve,
            queued: 0,
        };
        let bytes = data_json.as_bytes();
        let mut offset = 0usize;
        let mut index = 0u32;
        while offset < bytes.len() {
            if !self.is_current_link(link_id) {
                return false;
            }
            let end = (offset + snapshot_part_bytes(bytes.len())).min(bytes.len());
            let part = SnapshotChunkPart {
                index,
                count,
                total_bytes: data_json.len() as u64,
                data_base64: STANDARD.encode(&bytes[offset..end]),
            };
            let part_json = serde_json::to_string(&snapshot_chunk_response(part))
                .expect("node frames serialize");
            let frame = response_frame_from_parts(&id_json, &part_json);
            let frame_len = frame.len();
            if frame_len > NODE_FRAME_MAX_BYTES || !self.queue_on_link(link_id, frame, true) {
                return false;
            }
            reservation.queued += frame_len;
            offset = end;
            index += 1;
            tokio::task::yield_now().await;
        }
        true
    }

    fn is_current_link(&self, link_id: u64) -> bool {
        self.lock()
            .socket
            .as_ref()
            .is_some_and(|socket| socket.id == link_id)
    }

    fn queue_on_link(&self, link_id: u64, frame: String, chunk: bool) -> bool {
        let state = self.lock();
        let Some(socket) = &state.socket else {
            return false;
        };
        if socket.id != link_id {
            return false;
        }
        Self::queue_frame(socket, frame, chunk)
    }

    fn release_chunk_reservation(&self, link_id: u64, bytes: usize) {
        if bytes == 0 {
            return;
        }
        let state = self.lock();
        if let Some(socket) = &state.socket
            && socket.id == link_id
        {
            atomic_sub_saturating(&socket.chunk_inflight, bytes);
        }
    }

    fn send_error_on_link(
        &self,
        link_id: u64,
        request_id: &str,
        status: u16,
        code: &'static str,
        message: &str,
    ) -> bool {
        let data = NodeHttpResponse {
            status,
            body: Some(ApiError::new(status, code, message).body()),
        };
        let id_json = serde_json::to_string(request_id).expect("node frames serialize");
        let data_json = serde_json::to_string(&data).expect("node frames serialize");
        let frame = response_frame_from_parts(&id_json, &data_json);
        frame.len() <= NODE_FRAME_MAX_BYTES && self.queue_on_link(link_id, frame, false)
    }

    /// An update participant's message, on an ordinary link or an
    /// update-only one ([`pirc_protocol::updater`]). Refused, with the
    /// code to tell the participant, when there is no such link or the link
    /// has a backlog.
    pub fn send_updater(
        &self,
        message: &NodeMessage,
    ) -> Result<(), pirc_protocol::updater::RefusalCode> {
        use pirc_protocol::updater::RefusalCode;
        let state = self.lock();
        let Some(socket) = &state.socket else {
            return Err(RefusalCode::Unavailable);
        };
        if !(state.registered || state.update_only.is_some()) {
            return Err(RefusalCode::Unavailable);
        }
        if socket.buffered.load(Ordering::Acquire) > UPDATER_BACKLOG_MAX_BYTES {
            return Err(RefusalCode::Busy);
        }
        if Self::queue(socket, frame(message)) {
            Ok(())
        } else {
            Err(RefusalCode::Unavailable)
        }
    }

    /// `sendAgentFrame`: frames that need a registered link (agent
    /// requests, mirrored memory). False when there is none or the frame is
    /// larger than [`NODE_FRAME_MAX_BYTES`], so the caller can answer or
    /// retry later.
    pub fn send_agent_frame(&self, message: &NodeMessage) -> bool {
        let state = self.lock();
        let (Some(socket), true) = (&state.socket, state.registered) else {
            return false;
        };
        let frame = frame(message);
        frame.len() <= NODE_FRAME_MAX_BYTES && Self::queue(socket, frame)
    }

    /// The inference relay's `send` (`model_start`, `model_cancel`): as
    /// [`LinkSender::send_agent_frame`], and false when the frame would
    /// push the socket's backlog past [`INFERENCE_BUFFER_MAX_BYTES`].
    pub fn send_inference(&self, message: &NodeMessage) -> bool {
        let state = self.lock();
        let (Some(socket), true) = (&state.socket, state.registered) else {
            return false;
        };
        let frame = frame(message);
        frame.len() <= NODE_FRAME_MAX_BYTES
            && socket.buffered.load(Ordering::Acquire) + frame.len() <= INFERENCE_BUFFER_MAX_BYTES
            && Self::queue(socket, frame)
    }
}

fn frame(message: &NodeMessage) -> String {
    serde_json::to_string(message).expect("node frames serialize")
}

/// The existing 413 `payload_too_large` error with a response-specific message.
fn response_too_large(message: &str) -> NodeHttpResponse {
    NodeHttpResponse {
        status: 413,
        body: Some(ApiError::new(413, "payload_too_large", message).body()),
    }
}

const RESPONSE_PREFIX: &str = r#"{"type":"response","requestId":"#;
const RESPONSE_MIDDLE: &str = r#","data":"#;
const RESPONSE_SUFFIX: &str = "}";

/// The serialized `NodeMessage::Response` envelope length, with `data_json`
/// already serialized so an oversized answer need not be copied into a frame.
fn response_frame_len(id_json: &str, data_json: &str) -> usize {
    RESPONSE_PREFIX.len() + id_json.len() + RESPONSE_MIDDLE.len() + data_json.len() + 1
}

fn response_frame_from_parts(id_json: &str, data_json: &str) -> String {
    let mut frame = String::with_capacity(response_frame_len(id_json, data_json));
    frame.push_str(RESPONSE_PREFIX);
    frame.push_str(id_json);
    frame.push_str(RESPONSE_MIDDLE);
    frame.push_str(data_json);
    frame.push_str(RESPONSE_SUFFIX);
    frame
}

/// Whether this request is the Gateway's opted-in session snapshot read.
fn snapshot_chunks_allowed(request: &NodeHttpRequest) -> bool {
    if request.method != HttpMethod::Get {
        return false;
    }
    let Some((path, query)) = request.url.split_once('?') else {
        return false;
    };
    let Some(rest) = path.strip_prefix("/api/sessions/") else {
        return false;
    };
    let Some(session_id) = rest.strip_suffix("/snapshot") else {
        return false;
    };
    !session_id.is_empty()
        && !session_id.contains('/')
        && query.split('&').any(|pair| pair == SNAPSHOT_CHUNK_QUERY)
}

fn snapshot_chunk_count(total_bytes: usize) -> Option<u32> {
    if total_bytes == 0 || total_bytes > SNAPSHOT_CHUNK_MAX_BYTES {
        return None;
    }
    let count = total_bytes.div_ceil(snapshot_part_bytes(total_bytes));
    (count <= SNAPSHOT_CHUNK_MAX_PARTS).then_some(count as u32)
}

/// The bytes of each part of a chunked snapshot of `total_bytes`.
fn snapshot_part_bytes(total_bytes: usize) -> usize {
    total_bytes
        .div_ceil(SNAPSHOT_CHUNK_MAX_PARTS)
        .clamp(SNAPSHOT_PART_BYTES, SNAPSHOT_CHUNK_BYTES)
}

fn snapshot_chunk_response(part: SnapshotChunkPart) -> NodeHttpResponse {
    let mut body = serde_json::Map::new();
    body.insert(
        SNAPSHOT_CHUNK_FIELD.to_owned(),
        serde_json::to_value(part).expect("snapshot chunk serializes"),
    );
    NodeHttpResponse {
        status: 200,
        body: Some(Value::Object(body)),
    }
}

/// Upper bound on the encoded frames of a chunked response: base64 parts plus
/// a fixed envelope allowance per part.
fn snapshot_batch_bytes(id_json: &str, total_bytes: usize, count: u32) -> usize {
    let mut base64 = 0usize;
    let mut remaining = total_bytes;
    for _ in 0..count {
        let chunk = remaining.min(snapshot_part_bytes(total_bytes));
        base64 = base64.saturating_add(chunk.div_ceil(3) * 4);
        remaining -= chunk;
    }
    base64.saturating_add((id_json.len() + 512).saturating_mul(count as usize))
}

fn atomic_add_bounded(counter: &AtomicUsize, add: usize, max: usize) -> bool {
    let mut current = counter.load(Ordering::Acquire);
    loop {
        let Some(next) = current.checked_add(add) else {
            return false;
        };
        if next > max {
            return false;
        }
        match counter.compare_exchange_weak(current, next, Ordering::AcqRel, Ordering::Acquire) {
            Ok(_) => return true,
            Err(actual) => current = actual,
        }
    }
}

fn atomic_sub_saturating(counter: &AtomicUsize, sub: usize) {
    let _ = counter.fetch_update(Ordering::AcqRel, Ordering::Acquire, |current| {
        Some(current.saturating_sub(sub))
    });
}

/// Connect to `config.daemon_url` and keep connected until the node closes
/// (owner: **core**). Reproduce `runtime.ts`:
///
/// - URL: `/node/connect` resolved against the daemon URL; one with
///   username, password, query or fragment is refused ("Invalid daemon
///   URL"). Headers `x-pirc-node-id` and `authorization: Bearer <token>`;
///   at most [`NODE_FRAME_MAX_BYTES`] per message; `wss://` through rustls
///   (ring) with the platform's roots.
/// - On open: `register` (protocol [`pirc_protocol::NODE_PROTOCOL_VERSION`],
///   role, the store's workspaces of this node with `roles` from
///   `pirc_agent::roles` for directory workspaces, left out when they fail
///   to load), then `heartbeat` every [`HEARTBEAT_MS`].
/// - Events: every [`crate::events::EventHub`] event goes out as `event`
///   while registered (none are replayed after a reconnect).
/// - Activity: after `registered`, and [`ACTIVITY_COALESCE_MS`] after the
///   first `node.activity` notification (one timer, not reset), send
///   `activity` with every open run (`store.active_runs()`) and every
///   write-lease holder (`writes.holders()`, `writeLease: true`).
/// - The hooks of the module table above; on close, reconnect after
///   [`RECONNECT_MS`] unless the node is closing. A 4426 close (protocol
///   mismatch) is logged as an error the first time and as a warning after
///   that, and its retries back off ([`reconnect_delay`]) until the node
///   registers again. A 1008 close before registration logs its reason.
pub async fn run(node: Node) {
    let endpoint = match endpoint(&node.config.daemon_url) {
        Ok(endpoint) => endpoint,
        Err(error) => {
            crate::log::error(&error);
            return;
        }
    };
    let link = node.link.clone();
    let _events = node.events.subscribe_all(Arc::new(move |event| {
        if link.is_registered() {
            link.send(&NodeMessage::Event {
                session_id: event.session_id.clone(),
                event: event.to_map(),
            });
        }
    }));
    let activity = tokio::spawn(coalesce_activity(node.clone()));
    let mut terminated = node.terminated();
    // A refusal of the node's credentials is reported once, not on every
    // retry, until the node registers again.
    let mut refusal_reported = false;
    // Consecutive closes for a protocol mismatch.
    let mut mismatches: u32 = 0;
    loop {
        if node.closing() {
            break;
        }
        let ended = connect(&node, &endpoint, &mut terminated, LinkTiming::default()).await;
        if ended.registered {
            refusal_reported = false;
            mismatches = 0;
        }
        if ended.close_code == Some(PROTOCOL_MISMATCH_CLOSE) {
            mismatches = mismatches.saturating_add(1);
            let message = format!(
                "daemon rejected this node protocol version; upgrade the daemon and node together: {}; \
                 retrying in {} s",
                ended.close_reason,
                reconnect_delay(mismatches).as_secs()
            );
            let line = if mismatches == 1 {
                crate::log::error_event("node_link_refused", &message)
            } else {
                crate::log::warn_event("node_link_refused", &message)
            };
            line.id("node", &node.config.node_id)
                .code("node_protocol_mismatch")
                .field("attempt", mismatches)
                .emit();
        } else {
            mismatches = 0;
        }
        if !ended.registered && ended.close_code == Some(1008) {
            let reason = if ended.close_reason.is_empty() {
                "no close reason"
            } else {
                ended.close_reason.as_str()
            };
            crate::log::warn(&format!(
                "daemon rejected this node's registration (close 1008): {reason}; fix the node's \
                 workspaces or role files, then retry"
            ));
        }
        // The gateway answers the handshake 401; an older one closes the
        // link with 4401 instead.
        let refusal = if ended.refused_handshake {
            Some("HTTP 401".to_owned())
        } else if ended.close_code == Some(INVALID_NODE_CREDENTIALS_CLOSE) {
            Some(format!("closed {INVALID_NODE_CREDENTIALS_CLOSE}"))
        } else {
            None
        };
        if let Some(refusal) = refusal
            && !refusal_reported
        {
            refusal_reported = true;
            crate::log::error_event(
                "node_link_refused",
                format!(
                    "the gateway refused this node's credentials ({refusal}): \
                 PIRC_NODE_ID and PIRC_NODE_TOKEN must match an entry of the gateway's \
                 PIRC_NODE_TOKENS; retrying every {} s without logging this again",
                    RECONNECT_MS / 1000
                ),
            )
            .id("node", &node.config.node_id)
            .code("invalid_node_credentials")
            .emit();
        }
        if node.closing() || *terminated.borrow() {
            break;
        }
        tokio::select! {
            () = tokio::time::sleep(reconnect_delay(mismatches)) => {}
            () = stopped(&mut terminated) => break,
        }
    }
    activity.abort();
}

/// The wait before the next connection: [`RECONNECT_MS`], and after
/// `mismatches` consecutive protocol-mismatch closes that doubled that many
/// times, up to [`PROTOCOL_MISMATCH_RETRY_MAX_MS`]. A node the gateway cannot
/// serve until one side is upgraded stops asking every few seconds.
fn reconnect_delay(mismatches: u32) -> Duration {
    let delay = RECONNECT_MS.saturating_mul(1 << mismatches.min(10));
    Duration::from_millis(if mismatches == 0 {
        RECONNECT_MS
    } else {
        delay.min(PROTOCOL_MISMATCH_RETRY_MAX_MS)
    })
}

/// `new URL('/node/connect', daemonUrl)`, refusing credentials, a query or
/// a fragment ("Invalid daemon URL").
pub fn endpoint(daemon_url: &str) -> Result<Url, String> {
    let invalid = || "Invalid daemon URL".to_owned();
    let url = Url::parse(daemon_url)
        .and_then(|base| base.join("/node/connect"))
        .map_err(|_| invalid())?;
    if !url.username().is_empty()
        || url.password().is_some()
        || url.query().is_some_and(|query| !query.is_empty())
        || url.fragment().is_some_and(|fragment| !fragment.is_empty())
    {
        return Err(invalid());
    }
    Ok(url)
}

/// A line of a link that failed. The error is the transport library's own
/// text: what failed on the socket, never a frame.
fn transport_failure(node: &Node, message: &str, fatal: bool) {
    let line = if fatal {
        crate::log::error_event("node_link_failed", message)
    } else {
        crate::log::warn_event("node_link_failed", message)
    };
    line.id("node", &node.config.node_id).emit();
}

/// The TLS settings of `wss://`: rustls with ring and the platform's roots.
fn tls() -> Result<Arc<rustls::ClientConfig>, String> {
    use rustls_platform_verifier::BuilderVerifierExt;
    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let config = rustls::ClientConfig::builder_with_provider(provider)
        .with_safe_default_protocol_versions()
        .map_err(|error| error.to_string())?
        .with_platform_verifier()
        .map_err(|error| error.to_string())?
        .with_no_client_auth();
    Ok(Arc::new(config))
}

/// How a [`connect`] ended.
#[derive(Default)]
struct Ended {
    /// The gateway's close code, if it sent one.
    close_code: Option<u16>,
    /// The reason that came with it.
    close_reason: String,
    /// The gateway accepted the registration on this connection.
    registered: bool,
    /// The gateway answered the handshake `401`, refusing the credentials.
    refused_handshake: bool,
}

/// The WebSocket handshake with the gateway, abandoned after `timeout`.
async fn open_socket(
    request: tokio_tungstenite::tungstenite::handshake::client::Request,
    config: WebSocketConfig,
    connector: Option<Connector>,
    timeout: Duration,
) -> Result<
    (
        tokio_tungstenite::WebSocketStream<
            tokio_tungstenite::MaybeTlsStream<tokio::net::TcpStream>,
        >,
        tokio_tungstenite::tungstenite::handshake::client::Response,
    ),
    tokio_tungstenite::tungstenite::Error,
> {
    match tokio::time::timeout(
        timeout,
        connect_async_tls_with_config(request, Some(config), true, connector),
    )
    .await
    {
        Ok(opened) => opened,
        Err(_) => Err(tokio_tungstenite::tungstenite::Error::Io(
            std::io::Error::new(
                std::io::ErrorKind::TimedOut,
                format!(
                    "connecting to the gateway took longer than {} s",
                    timeout.as_secs().max(1)
                ),
            ),
        )),
    }
}

/// The link's clocks; [`LinkTiming::default`] holds the constants above, a
/// test gives shorter ones.
#[derive(Clone, Copy)]
struct LinkTiming {
    connect: Duration,
    heartbeat: Duration,
    idle: Duration,
    chromium_recheck: Duration,
}

impl Default for LinkTiming {
    fn default() -> Self {
        Self {
            connect: Duration::from_millis(CONNECT_TIMEOUT_MS),
            heartbeat: Duration::from_millis(HEARTBEAT_MS),
            idle: Duration::from_millis(LINK_IDLE_MS),
            chromium_recheck: Duration::from_millis(CHROMIUM_RECHECK_MS),
        }
    }
}

/// Write one frame, giving up when `idle` fires first: a frame that cannot
/// even be buffered for that long means the network is gone (the gateway
/// itself drops a node it has not heard from for as long). `Err(None)` is
/// that stall, `Err(Some(_))` a failed write.
async fn write_within(
    sink: &mut (impl SinkExt<Message, Error = tokio_tungstenite::tungstenite::Error> + Unpin),
    message: Message,
    idle: &mut std::pin::Pin<&mut tokio::time::Sleep>,
) -> Result<(), Option<tokio_tungstenite::tungstenite::Error>> {
    tokio::select! {
        sent = sink.send(message) => sent.map_err(Some),
        () = idle => Err(None),
    }
}

/// One connection, from the handshake until the socket closes or the node
/// terminates it.
async fn connect(
    node: &Node,
    endpoint: &Url,
    terminated: &mut watch::Receiver<bool>,
    timing: LinkTiming,
) -> Ended {
    let mut request = match endpoint.as_str().into_client_request() {
        Ok(request) => request,
        Err(error) => {
            transport_failure(node, &format!("node transport failure: {error}"), true);
            return Ended::default();
        }
    };
    let headers = request.headers_mut();
    for (name, value) in [
        ("x-pirc-node-id", node.config.node_id.clone()),
        (
            "authorization",
            format!("Bearer {}", node.config.node_token),
        ),
    ] {
        match HeaderValue::from_str(&value) {
            Ok(value) => {
                headers.insert(name, value);
            }
            Err(_) => {
                transport_failure(
                    node,
                    "node transport failure: invalid node credentials header",
                    true,
                );
                return Ended::default();
            }
        }
    }
    let connector = if endpoint.scheme() == "wss" {
        match tls() {
            Ok(config) => Some(Connector::Rustls(config)),
            Err(error) => {
                transport_failure(node, &format!("node transport failure: TLS: {error}"), true);
                return Ended::default();
            }
        }
    } else {
        Some(Connector::Plain)
    };
    let config = WebSocketConfig::default()
        .max_message_size(Some(NODE_FRAME_MAX_BYTES))
        .max_frame_size(Some(NODE_FRAME_MAX_BYTES));
    let opened = tokio::select! {
        opened = open_socket(request, config, connector, timing.connect) => opened,
        () = stopped(terminated) => return Ended::default(),
    };
    let socket = match opened {
        Ok((socket, _)) => socket,
        Err(tokio_tungstenite::tungstenite::Error::Http(response))
            if response.status() == StatusCode::UNAUTHORIZED =>
        {
            return Ended {
                refused_handshake: true,
                ..Ended::default()
            };
        }
        Err(error) => {
            transport_failure(node, &format!("node transport failure: {error}"), false);
            return Ended::default();
        }
    };
    // Reading roles and git files is blocking IO, off the async task.
    let registration = tokio::select! {
        registration = registration(node) => registration,
        () = stopped(terminated) => return Ended::default(),
    };
    let register = NodeMessage::Register(registration);
    let encoded_len = frame(&register).len();
    if encoded_len > NODE_FRAME_MAX_BYTES {
        crate::log::error(&format!(
            "registration frame is {encoded_len} bytes, exceeding the {NODE_FRAME_MAX_BYTES} \
             byte node frame limit; stop the node and archive workspaces with `pirc-node \
             archive --archive <workspace-id> --apply`, or remove role files from its \
             workspaces, before reconnecting"
        ));
        return Ended::default();
    }
    // What the Gateway was last told about Chromium: this registration's.
    let mut told = match &register {
        NodeMessage::Register(registration) => registration
            .host
            .as_ref()
            .and_then(|host| host.chromium.clone()),
        _ => None,
    };
    let (mut sink, mut stream) = socket.split();
    let mut queue = node.link.open();
    let id = queue.id;
    node.link.send(&register);
    let start = tokio::time::Instant::now() + timing.heartbeat;
    let mut heartbeat = tokio::time::interval_at(start, timing.heartbeat);
    // A look at the host Chromium on a slow timer, and whenever its version
    // was read anew (a launch check); each tells the Gateway only a change.
    let mut recheck = tokio::time::interval_at(
        tokio::time::Instant::now() + timing.chromium_recheck,
        timing.chromium_recheck,
    );
    let chromium_reads = node.browser.chromium_reads();
    // The last time anything came from the gateway (or the node finished
    // handling it: its own slowness is not the network's); the link is dead
    // `timing.idle` after it.
    let mut heard = tokio::time::Instant::now();
    let silence = tokio::time::sleep_until(heard + timing.idle);
    tokio::pin!(silence);
    let mut registered = false;
    let mut close_code: Option<u16> = None;
    let mut close_reason = String::new();
    // After our own close frame, nothing more is read or sent but the
    // closing handshake, which the gateway gets [`CLOSE_HANDSHAKE_MS`] to
    // finish.
    let mut closing = false;
    let handshake = tokio::time::sleep(Duration::MAX);
    tokio::pin!(handshake);
    loop {
        tokio::select! {
            () = &mut handshake, if closing => break,
            frame = queue.recv(), if !closing => {
                let Some(frame) = frame else { break };
                let sent = write_within(&mut sink, Message::text(frame.clone()), &mut silence).await;
                queue.written(&frame);
                match sent {
                    Ok(()) => {}
                    Err(Some(error)) => {
                        transport_failure(node, &format!("node transport failure: {error}"), false);
                        break;
                    }
                    Err(None) => {
                        warn_silent(heard);
                        break;
                    }
                }
            }
            _ = heartbeat.tick(), if !closing => {
                node.link.send(&NodeMessage::Heartbeat { host: None });
                // The transport-level probe: the peer's library answers it
                // with a Pong without the gateway's code being involved.
                match write_within(&mut sink, Message::Ping(Default::default()), &mut silence).await {
                    Ok(()) => {}
                    Err(Some(error)) => {
                        transport_failure(node, &format!("node transport failure: {error}"), false);
                        break;
                    }
                    Err(None) => {
                        warn_silent(heard);
                        break;
                    }
                }
            }
            () = async {
                tokio::select! {
                    _ = recheck.tick() => {}
                    () = chromium_read(chromium_reads.as_deref()) => {}
                }
            }, if !closing => {
                // Looking may run `--version` (a few seconds at most): that
                // time is the node's own, not the network's silence.
                let looking = tokio::time::Instant::now();
                tell_chromium_change(node, &mut told).await;
                let extended = silence.deadline() + looking.elapsed();
                silence.as_mut().reset(extended);
            }
            () = &mut silence, if !closing => {
                warn_silent(heard);
                break;
            }
            () = stopped(terminated) => {
                // `socket.terminate()`: no close frame.
                break;
            }
            message = stream.next() => {
                if message.is_some() {
                    heard = tokio::time::Instant::now();
                    silence.as_mut().reset(heard + timing.idle);
                }
                let text = match message {
                    None => break,
                    Some(Err(error)) => {
                        transport_failure(node, &format!("node transport failure: {error}"), false);
                        break;
                    }
                    Some(Ok(Message::Close(frame))) => {
                        if let Some(frame) = frame {
                            close_code = Some(frame.code.into());
                            close_reason = frame.reason.to_string();
                        }
                        if closing {
                            break;
                        }
                        continue;
                    }
                    Some(Ok(Message::Text(text))) => text.to_string(),
                    // `raw.toString()`: binary frames are read as text too.
                    Some(Ok(Message::Binary(bytes))) => String::from_utf8_lossy(&bytes).into_owned(),
                    Some(Ok(_)) => continue,
                };
                if closing {
                    continue;
                }
                let Ok(value) = serde_json::from_str::<Value>(&text) else {
                    closing = true;
                    handshake
                        .as_mut()
                        .reset(tokio::time::Instant::now() + Duration::from_millis(CLOSE_HANDSHAKE_MS));
                    let frame = CloseFrame {
                        code: CloseCode::Invalid,
                        reason: "invalid JSON".into(),
                    };
                    if sink.send(Message::Close(Some(frame))).await.is_err() {
                        break;
                    }
                    continue;
                };
                let Some(message) = gateway_message(value) else {
                    continue;
                };
                handle(node, id, &mut registered, message).await;
                heard = tokio::time::Instant::now();
                silence.as_mut().reset(heard + timing.idle);
            }
        }
    }
    drop(sink);
    drop(stream);
    let ended = Ended {
        close_code,
        close_reason,
        registered,
        refused_handshake: false,
    };
    if !node.link.close(id) {
        return ended;
    }
    // A temporary disconnect is not a catalog revocation: keep the last
    // validated catalog in memory so running work keeps its approved mode.
    // The Gateway sends its current catalog after the next registration and
    // `replace_modes` enforces changes and removals then. Invalid or empty
    // catalogs still revoke explicitly.
    node.agent_gateway.disconnect();
    node.reader.disconnect();
    node.mirror.disconnect();
    node.inference.disconnect();
    node.streams.close_all();
    ended
}

/// The link heard nothing since `heard`: it is dropped and reconnects.
fn warn_silent(heard: tokio::time::Instant) {
    crate::log::warn(&format!(
        "the gateway link was silent for {} s (no message, ping reply or heartbeat answer); \
         closing it to reconnect",
        heard.elapsed().as_secs()
    ));
}

/// A frame the link schema accepts, else `None` (ignored).
fn gateway_message(value: Value) -> Option<GatewayMessage> {
    let is_modes = value.get("type").and_then(Value::as_str) == Some("modes");
    let message = match serde_json::from_value::<GatewayMessage>(value) {
        Ok(message) => message,
        Err(error) if is_modes => {
            // An invalid catalog revokes old grants; ignoring it would keep
            // capabilities the gateway may have intended to remove.
            crate::log::warn(&format!(
                "invalid gateway modes catalog; revoking modes: {error}"
            ));
            return Some(GatewayMessage::Modes { modes: Vec::new() });
        }
        Err(_) => return None,
    };
    let message = match message {
        // A digest beyond the shared limits still answers its read (which
        // would otherwise wait until its timeout), as an error.
        GatewayMessage::ReaderEnd {
            request_id: id,
            result,
        } if request_id(&id) && !reader_result_within_limits(&result) => {
            GatewayMessage::ReaderEnd {
                request_id: id,
                result: Err(ReaderError {
                    code: "reader_invalid_output".to_owned(),
                    message: "The gateway's page digest is beyond its limits".to_owned(),
                }),
            }
        }
        message => message,
    };
    within_limits(&message).then_some(message)
}

/// Characters, as the reader's limits count them.
fn chars(text: &str) -> usize {
    text.chars().count()
}

/// A digest within [`pirc_protocol::reader`]'s limits (the Gateway keeps
/// to them), or a short error.
fn reader_result_within_limits(result: &Result<ReaderDigest, ReaderError>) -> bool {
    match result {
        Ok(digest) => {
            digest
                .title
                .as_ref()
                .is_none_or(|title| chars(title) <= DIGEST_TITLE_MAX_CHARS)
                && digest.facts.len() <= DIGEST_FACTS_MAX
                && digest
                    .facts
                    .iter()
                    .all(|fact| chars(fact) <= DIGEST_FACT_MAX_CHARS)
                && digest
                    .answer
                    .as_ref()
                    .is_none_or(|answer| chars(answer) <= DIGEST_ANSWER_MAX_CHARS)
                && digest.links.len() <= DIGEST_LINKS_MAX
                && digest
                    .links
                    .iter()
                    .all(|link| chars(link) <= READER_LINK_MAX_CHARS)
        }
        Err(error) => {
            (1..=100).contains(&chars(&error.code))
                && chars(&error.message) <= READER_ERROR_MAX_CHARS
        }
    }
}

/// The longest reader error message the Node passes on.
const READER_ERROR_MAX_CHARS: usize = 2_000;

/// JS string length (UTF-16 units).
fn length(text: &str) -> usize {
    text.encode_utf16().count()
}

fn request_id(id: &str) -> bool {
    (1..=100).contains(&length(id))
}

/// The refinements of `daemonMessageSchema` that serde does not express.
fn within_limits(message: &GatewayMessage) -> bool {
    match message {
        GatewayMessage::ModelDelta { request_id: id, .. }
        | GatewayMessage::ModelEnd { request_id: id, .. }
        | GatewayMessage::ModelError { request_id: id, .. }
        | GatewayMessage::AgentResponse { request_id: id, .. }
        | GatewayMessage::ReaderEnd { request_id: id, .. } => request_id(id),
        GatewayMessage::MemoryMirrorAck { ledger_key, .. } => {
            ledger_key.len() == 16
                && ledger_key
                    .bytes()
                    .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte))
        }
        GatewayMessage::Request {
            request_id: id,
            data,
            ..
        } => {
            request_id(id)
                && data.url.starts_with("/api/")
                && length(&data.url) <= 8192
                && !data.user.is_empty()
                && data
                    .content_type
                    .as_ref()
                    .is_none_or(|content_type| length(content_type) <= 200)
        }
        GatewayMessage::TerminalOpen {
            stream_id,
            user,
            session_id,
            terminal_id,
            ..
        } => {
            request_id(stream_id)
                && !user.is_empty()
                && !session_id.is_empty()
                && !terminal_id.is_empty()
        }
        GatewayMessage::RegistrationError { .. }
        | GatewayMessage::Registered { .. }
        | GatewayMessage::Modes { .. }
        | GatewayMessage::Models { .. }
        | GatewayMessage::HeartbeatAck
        | GatewayMessage::UpdateOnly { .. }
        | GatewayMessage::UpdaterRefused { .. }
        | GatewayMessage::TerminalInput { .. }
        | GatewayMessage::TerminalClose { .. } => true,
        // The outer layer, as the Gateway checks it on its side of the link.
        GatewayMessage::Updater(envelope) => envelope
            .check(&pirc_protocol::updater::SPOKEN_ENVELOPE_VERSIONS)
            .is_ok(),
    }
}

/// One frame from the gateway on socket `id`.
async fn handle(node: &Node, id: u64, registered: &mut bool, message: GatewayMessage) {
    match message {
        GatewayMessage::RegistrationError {
            status,
            code,
            message,
        } => {
            crate::log::error_event(
                "node_registration_failed",
                format!("{message} (status {status}, code {code})"),
            )
            .id("node", &node.config.node_id)
            .field("status", status)
            .code(&code)
            .emit();
            return;
        }
        GatewayMessage::Registered {
            models, mirrors, ..
        } => {
            *registered = true;
            node.link.set_registered(id);
            node.command_domains.new_link();
            node.agent_gateway.connect();
            node.reader.connect();
            node.mirror.connect(mirrors.unwrap_or_default()).await;
            send_activity(node);
            send_kept_reports(node);
            let providers: Vec<String> = models.providers.keys().cloned().collect();
            node.models.set(models, node.models.inference());
            crate::log::info_event(
                "node_link_registered",
                format!(
                    "registered with daemon {}; providers: {}",
                    node.config.daemon_url,
                    providers.join(", ")
                ),
            )
            .id("node", &node.config.node_id)
            .emit();
            return;
        }
        GatewayMessage::UpdateOnly {
            envelope,
            node_protocol,
        } => {
            if !*registered && pirc_protocol::updater::SPOKEN_ENVELOPE_VERSIONS.contains(&envelope)
            {
                node.link.set_update_only(id, envelope);
                crate::log::warn(&format!(
                    "the gateway runs node protocol {node_protocol} and this node {NODE_PROTOCOL_VERSION}: \
                     the link is update-only (updater envelope {envelope}); this node does no work \
                     until it is updated to the gateway's version"
                ));
            }
            return;
        }
        GatewayMessage::Updater(envelope) => {
            if *registered || node.link.is_update_only() {
                node.participant.deliver(&envelope.frame());
            }
            return;
        }
        GatewayMessage::UpdaterRefused { id: refused, code } => {
            if *registered || node.link.is_update_only() {
                node.participant.deliver(
                    &serde_json::json!({ "type": "updater_refused", "id": refused, "code": code }),
                );
            }
            return;
        }
        _ => {}
    }
    if !*registered {
        return;
    }
    match message {
        frame @ (GatewayMessage::ModelDelta { .. }
        | GatewayMessage::ModelEnd { .. }
        | GatewayMessage::ModelError { .. }) => node.inference.receive(frame),
        GatewayMessage::Modes { modes } => {
            let unique: std::collections::BTreeSet<_> = modes.iter().map(|mode| &mode.id).collect();
            if unique.len() != modes.len() || modes.iter().any(|mode| mode.validate().is_err()) {
                node.replace_modes(Vec::new()).await;
            } else {
                node.replace_modes(modes).await;
            }
        }
        GatewayMessage::Models { models } => {
            let providers: Vec<String> = models.providers.keys().cloned().collect();
            node.models.set(models, node.models.inference());
            crate::log::info(&format!(
                "models updated by daemon; new agents use them; providers: {}",
                providers.join(", ")
            ));
        }
        GatewayMessage::Request {
            request_id,
            data,
            client_request,
        } => {
            let node = node.clone();
            let chunked = snapshot_chunks_allowed(&data);
            let permit = if chunked {
                match node.link.begin_snapshot_request(id) {
                    Some(permit) => Some(permit),
                    None => {
                        node.link.send_error_on_link(
                            id,
                            &request_id,
                            429,
                            "too_many_requests",
                            SNAPSHOT_PRESSURE_MESSAGE,
                        );
                        return;
                    }
                }
            } else {
                None
            };
            let client = client_request
                .filter(|id| crate::log::valid_request_id(id))
                .map(std::sync::Arc::from);
            tokio::spawn(async move {
                let _permit = permit;
                let handled = node.router.handle(&node, data);
                let data = crate::log::with_request(client, handled).await;
                node.link
                    .send_response(id, &request_id, &data, chunked)
                    .await;
            });
        }
        GatewayMessage::TerminalOpen {
            stream_id,
            user,
            session_id,
            terminal_id,
            kind,
        } => node.streams.open(
            &stream_id,
            kind.unwrap_or(TerminalKind::Terminal),
            &user,
            &session_id,
            &terminal_id,
        ),
        GatewayMessage::TerminalInput { stream_id, message } => {
            node.streams.input(&stream_id, message);
        }
        GatewayMessage::TerminalClose { stream_id } => node.streams.close(&stream_id),
        GatewayMessage::AgentResponse {
            request_id,
            status,
            body,
        } => node.agent_gateway.receive(&request_id, status, body),
        GatewayMessage::MemoryMirrorAck {
            ledger_key,
            watermark,
            rejected_end,
        } => {
            node.mirror
                .receive(ledger_key, watermark, rejected_end)
                .await;
        }
        GatewayMessage::ReaderEnd { request_id, result } => {
            node.reader.receive(&request_id, result);
        }
        GatewayMessage::HeartbeatAck
        | GatewayMessage::RegistrationError { .. }
        | GatewayMessage::Registered { .. }
        | GatewayMessage::UpdateOnly { .. }
        | GatewayMessage::Updater(_)
        | GatewayMessage::UpdaterRefused { .. } => {}
    }
}

/// What this node tells the Gateway about itself, with the host Chromium
/// against this release's minimum (P53) so About can show it, and which
/// machine it runs on (P77), for a chat node and a work node on one machine to
/// be shown as one host.
async fn host_report(node: &Node) -> HostReport {
    let report = HostReport::this_binary(crate::store::SCHEMA_VERSION)
        .with_machine(crate::machine::report().await);
    match node.browser.chromium().await {
        Some(chromium) => report.with_chromium(chromium),
        None => report,
    }
}

/// Resolves when the browser read the host Chromium's version anew; never
/// for a node whose browser does not.
async fn chromium_read(reads: Option<&tokio::sync::Notify>) {
    match reads {
        Some(reads) => reads.notified().await,
        None => std::future::pending().await,
    }
}

/// The frame that tells the Gateway the host Chromium is now `now`, or
/// `None` when it is what `told` says (or nothing is known). It is a
/// heartbeat carrying the host report: no new message type and no protocol
/// bump, since a Gateway that does not know the field reads it as a plain
/// heartbeat.
fn chromium_change(
    now: Option<pirc_protocol::ChromiumReport>,
    told: &Option<pirc_protocol::ChromiumReport>,
) -> Option<NodeMessage> {
    let now = now.filter(|now| told.as_ref() != Some(now))?;
    Some(NodeMessage::Heartbeat {
        host: Some(HostReport::this_binary(crate::store::SCHEMA_VERSION).with_chromium(now)),
    })
}

/// Look at the host Chromium and tell the Gateway if it changed since the
/// last time it was told. The look reuses the browser's own read of the
/// version, so it starts no Chromium.
async fn tell_chromium_change(node: &Node, told: &mut Option<pirc_protocol::ChromiumReport>) {
    let Some(frame) = chromium_change(node.browser.chromium().await, told) else {
        return;
    };
    if node.link.send(&frame)
        && let NodeMessage::Heartbeat { host: Some(host) } = frame
    {
        *told = host.chromium;
    }
}

/// The `register` frame: protocol, role and this node's workspaces, each
/// directory workspace with the roles its agents can start in.
pub(crate) async fn registration(node: &Node) -> Registration {
    let mut workspaces: Vec<_> = node
        .db
        .lock()
        .list_workspaces()
        .unwrap_or_default()
        .into_iter()
        .filter(|workspace| {
            workspace.host_id == node.config.node_id && !node.archive().contains_id(&workspace.id)
        })
        .collect();
    // A Gateway refuses a node with more than the limit, so one that is full
    // of projects goes without Work that has none.
    if workspaces.len() > MAX_WORKSPACES {
        workspaces.retain(|workspace| !crate::standalone::is(&workspace.id));
    }
    if workspaces.len() > MAX_WORKSPACES {
        crate::log::error(&workspace_state_limit_message(workspaces.len()));
    }
    let roots = workspaces
        .iter()
        .map(|workspace| Some(workspace.canonical_path.clone()))
        .collect();
    let details = workspace_details(node, roots).await;
    Registration {
        role: node.config.role,
        modes: node.config.modes.clone(),
        protocol: Some(i64::from(NODE_PROTOCOL_VERSION)),
        host: Some(host_report(node).await),
        updater: Some(pirc_protocol::UpdaterSupport::this_binary()),
        workspaces: workspaces
            .into_iter()
            .zip(details)
            .map(
                |(workspace, (roles, repo, ledger_key))| RegisteredWorkspace {
                    checkpoint_private: crate::checkpoints::continuation::is_workspace(
                        &node.db.lock(),
                        &workspace.id,
                    )
                    .unwrap_or(true),
                    id: workspace.id,
                    display_name: workspace.display_name,
                    mode: workspace.mode,
                    roles,
                    repo,
                    ledger_key,
                },
            )
            .map(|mut workspace| {
                // It has no folder that all its conversations share.
                if crate::standalone::is(&workspace.id) {
                    workspace.repo = None;
                    workspace.ledger_key = None;
                }
                workspace
            })
            .collect(),
    }
}

/// Each directory workspace root's roles ([`workspace_roles`]), repository
/// key (`repo::workspace_repo`) and memory ledger key ([`ledger_key`]), read
/// on a blocking thread; `None` for a root that is `None`, and for every root
/// if the reads fail.
pub async fn workspace_details(
    node: &Node,
    roots: Vec<Option<String>>,
) -> Vec<(Option<Vec<WorkspaceRole>>, Option<String>, Option<String>)> {
    let count = roots.len();
    let config = node.config.clone();
    let read = tokio::task::spawn_blocking(move || {
        roots
            .into_iter()
            .map(|root| match root {
                Some(root) => (
                    workspace_roles(&config, &root),
                    crate::repo::workspace_repo(std::path::Path::new(&root)),
                    Some(ledger_key(&root)),
                ),
                None => (None, None, None),
            })
            .collect()
    });
    match read.await {
        Ok(details) => details,
        Err(_) => {
            crate::log::warn_event(
                "workspace_read_failed",
                "workspace roles and repositories could not be read",
            )
            .emit();
            vec![(None, None, None); count]
        }
    }
}

/// The memory ledger key of a workspace root: the same key
/// `workspace_memory::scope` gives its sessions. Blocking: it reads the
/// file system.
pub fn ledger_key(root: &str) -> String {
    pirc_agent::features::memory::workspace::resolve_workspace_from_files(root).0
}

/// The newly configured workspace paths that are not already present in the
/// store, counted by canonical path (never by generated id): a configured
/// path already saved under another id is not new, while two distinct paths
/// with the same generated id are two new workspaces.
pub fn new_configured_paths<'a>(
    existing: &[crate::store::Workspace],
    configured: &'a [pirc_config::ConfigWorkspace],
) -> std::collections::HashSet<&'a std::path::Path> {
    let existing_paths: std::collections::HashSet<&str> = existing
        .iter()
        .map(|workspace| workspace.canonical_path.as_str())
        .collect();
    configured
        .iter()
        .filter(|workspace| !existing_paths.contains(workspace.path.to_string_lossy().as_ref()))
        .map(|workspace| workspace.path.as_path())
        .collect()
}

/// The actionable error when `root`'s roles exceed the per-workspace limit,
/// checked before creating a workspace. Malformed role files are not an error
/// here (they are logged and left out of registration as before).
pub fn workspace_role_limit_error(config: &pirc_config::NodeConfig, root: &str) -> Option<String> {
    let dirs = pirc_agent::roles::role_dirs(&config.config_dir.to_string_lossy(), root);
    match pirc_agent::roles::read_roles(&dirs) {
        Ok(roles) if roles.len() > MAX_ROLES => Some(role_limit_error(&dirs, roles.len())),
        _ => None,
    }
}

/// `roleBriefs(loadRoles(root))`, or `None` (logged) when they do not load:
/// a scheduled run then cannot pick a role there. Over-limit roles are all
/// reported (with the actionable error logged) so the gateway can refuse the
/// registration instead of silently dropping roles.
pub fn workspace_roles(config: &pirc_config::NodeConfig, root: &str) -> Option<Vec<WorkspaceRole>> {
    let dirs = pirc_agent::roles::role_dirs(&config.config_dir.to_string_lossy(), root);
    match pirc_agent::roles::read_roles(&dirs) {
        Ok(roles) => {
            if roles.len() > MAX_ROLES {
                crate::log::error(&role_limit_error(&dirs, roles.len()));
            }
            Some(
                pirc_agent::roles::role_briefs(&roles)
                    .into_iter()
                    .map(|brief| WorkspaceRole {
                        name: brief.name,
                        description: brief.description,
                        models: brief.models,
                        thinking: brief.thinking,
                        tools: brief.tools,
                        source: brief.source,
                        overrides: brief.overrides,
                    })
                    .collect(),
            )
        }
        Err(_) => {
            // The path and the error name the workspace's files.
            crate::log::warn_event("workspace_read_failed", "a workspace's roles do not load")
                .emit();
            None
        }
    }
}

/// Every open run and every write-lease holder, whole.
fn activity(node: &Node) -> crate::error::ApiResult<Vec<SessionActivity>> {
    let mut sessions: Vec<SessionActivity> = Vec::new();
    let runs = node.db.lock().active_run_rows()?;
    for (run_id, session_id, status) in runs {
        if node.runners.command_run_hidden(&session_id, &run_id) {
            continue;
        }
        let run = match status {
            RunStatus::Queued => SessionRun::Queued,
            RunStatus::Running => SessionRun::Running,
            RunStatus::WaitingInput => SessionRun::WaitingInput,
            RunStatus::Stopping => SessionRun::Stopping,
            _ => continue,
        };
        // A later run of the same session replaces an earlier one (TS's map).
        match sessions.iter_mut().find(|entry| entry.id == session_id) {
            Some(entry) => entry.run = Some(run),
            None => sessions.push(SessionActivity {
                id: session_id,
                run: Some(run),
                write_lease: None,
            }),
        }
    }
    for holder in node.writes.holders()? {
        match sessions.iter_mut().find(|entry| entry.id == holder) {
            Some(entry) => entry.write_lease = Some(true),
            None => sessions.push(SessionActivity {
                id: holder,
                run: None,
                write_lease: Some(true),
            }),
        }
    }
    Ok(sessions)
}

/// The round reports the Gateway may have missed while the link was down.
fn send_kept_reports(node: &Node) {
    for (session_id, report) in node.runners.kept_reports() {
        let mut event = serde_json::Map::new();
        event.insert("type".into(), pirc_protocol::run_checks::EVENT.into());
        event.insert("data".into(), report);
        node.link.send(&NodeMessage::Event { session_id, event });
    }
}

fn send_activity(node: &Node) {
    if node.link.is_registered() {
        match activity(node) {
            Ok(sessions) => {
                node.link.send(&NodeMessage::Activity { sessions });
            }
            Err(error) => crate::log::warn(&format!("activity inventory unavailable: {error}")),
        };
    }
}

/// `activityChanged`: one timer of [`ACTIVITY_COALESCE_MS`] from the first
/// change; changes while it runs go out with it.
async fn coalesce_activity(node: Node) {
    loop {
        node.activity.notified().await;
        tokio::time::sleep(Duration::from_millis(ACTIVITY_COALESCE_MS)).await;
        // Changes during the window are in this frame: their stored
        // notification must not start another timer.
        let _ = node.activity.notified().now_or_never();
        send_activity(&node);
    }
}

/// Resolves once the node terminates the link.
async fn stopped(terminated: &mut watch::Receiver<bool>) {
    if terminated.wait_for(|stop| *stop).await.is_err() {
        // The node is gone: nothing will ever stop the link but this.
        std::future::pending::<()>().await;
    }
}

#[cfg(test)]
mod tests {
    use pirc_protocol::{NodeRole, Registration};
    use serde_json::json;

    use super::*;

    #[test]
    fn a_protocol_mismatch_backs_off_to_a_few_minutes() {
        let secs = |mismatches| reconnect_delay(mismatches).as_secs();
        // Any other close keeps the usual retry.
        assert_eq!(secs(0), RECONNECT_MS / 1000);
        let delays: Vec<u64> = (1..=8).map(secs).collect();
        assert_eq!(delays, [6, 12, 24, 48, 96, 192, 300, 300]);
        assert_eq!(secs(u32::MAX), 300);
    }

    #[test]
    fn new_configured_paths_counts_distinct_paths_and_not_ids() {
        use serde_json::Map;
        let workspace = |id: &str, path: &str| crate::store::Workspace {
            id: id.to_owned(),
            host_id: "node".into(),
            display_name: path.into(),
            canonical_path: path.into(),
            defaults: Map::new(),
            mode: pirc_protocol::ModeId::new("directory").unwrap(),
        };
        let configured = |id: &str, path: &str| pirc_config::ConfigWorkspace {
            id: id.to_owned(),
            id_explicit: false,
            mode: pirc_protocol::ModeId::new("directory").unwrap(),
            path: path.into(),
            display_name: path.into(),
            defaults: Map::new(),
        };
        let existing = vec![workspace("workspace-1", "/saved/path")];
        let configured = [
            configured("workspace-2", "/saved/path"),
            configured("workspace-1", "/new/a"),
            configured("workspace-1", "/new/b"),
            configured("workspace-3", "/new/a"),
        ];
        let new_paths = new_configured_paths(&existing, &configured);
        let mut paths: Vec<&str> = new_paths
            .iter()
            .map(|path| path.to_str().unwrap())
            .collect();
        paths.sort_unstable();
        assert_eq!(paths, ["/new/a", "/new/b"]);
    }

    #[tokio::test]
    async fn over_limit_roles_are_reported_in_full_for_the_gateway_to_refuse() {
        let f = crate::workspace_memory::tests::Fixture::new().await;
        let root = f.node.config.workspaces[0].path.clone();
        let roles = root.join(".pirc/roles");
        std::fs::create_dir_all(&roles).unwrap();
        for index in 1..=100 {
            std::fs::write(
                roles.join(format!("role-{index:02}.md")),
                format!("---\ndescription: Role {index}\n---\n"),
            )
            .unwrap();
        }
        let reported = workspace_roles(&f.node.config, root.to_str().unwrap()).unwrap_or_default();
        assert_eq!(reported.len(), 101);
        let error = workspace_role_limit_error(&f.node.config, root.to_str().unwrap())
            .expect("over-limit roles");
        for needle in ["101", "100", "remove", ".pirc/roles"] {
            assert!(error.contains(needle), "{needle:?} missing from {error:?}");
        }
        f.node.close().await;
    }

    #[tokio::test]
    async fn activity_omits_only_the_exact_hidden_slash_command_run() {
        let f = crate::workspace_memory::tests::Fixture::new().await;
        let first = f.node.db.lock().create_run(&f.current).unwrap();
        f.node.runners.hide_command_run(&f.current, &first);
        assert!(
            activity(&f.node)
                .unwrap()
                .iter()
                .all(|entry| entry.id != f.current)
        );
        // A stale exact marker for an old run never hides a newer run of the
        // same session.
        f.node
            .db
            .lock()
            .update_run(&first, RunStatus::Interrupted, Some("test cleanup"))
            .unwrap();
        let second = f.node.db.lock().create_run(&f.current).unwrap();
        assert!(
            activity(&f.node)
                .unwrap()
                .iter()
                .any(|entry| entry.id == f.current && entry.run.is_some())
        );
        f.node.runners.unhide_command_run(&f.current, &first);
        f.node.runners.hide_command_run(&f.current, &second);
        assert!(
            activity(&f.node)
                .unwrap()
                .iter()
                .all(|entry| entry.id != f.current)
        );
        f.node.runners.unhide_command_run(&f.current, &second);
        assert!(
            activity(&f.node)
                .unwrap()
                .iter()
                .any(|entry| entry.id == f.current && entry.run.is_some())
        );
        f.node
            .db
            .lock()
            .update_run(&second, RunStatus::Interrupted, Some("test cleanup"))
            .unwrap();
        f.node.close().await;
    }

    #[tokio::test]
    async fn activity_keeps_orphan_host_owners_and_propagates_inventory_failure() {
        let f = crate::workspace_memory::tests::Fixture::new().await;
        f.node.db.lock().execute("INSERT INTO host_command_runs(id,session_id,workspace_id,runner_epoch,incarnation,request_id,state,created_at,updated_at) VALUES('orphan','deleted-session','removed-workspace',0,'old-node','request','unconfirmed',1,1)",[]).unwrap();
        let rows = activity(&f.node).unwrap();
        assert!(
            rows.iter()
                .any(|r| r.id == "deleted-session" && r.write_lease == Some(true))
        );
        f.node
            .db
            .lock()
            .execute_batch("PRAGMA foreign_keys=OFF; DROP TABLE host_command_resources; DROP TABLE host_command_runs;")
            .unwrap();
        assert!(activity(&f.node).is_err());
        f.node.close().await;
    }

    #[tokio::test]
    async fn a_gateway_that_never_answers_the_handshake_times_out() {
        // Accepts the TCP connection and stays silent, as a peer behind a
        // network that drops packets does for the whole attempt.
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("ws://{}/node/connect", listener.local_addr().unwrap());
        let held = tokio::spawn(async move {
            let accepted = listener.accept().await;
            tokio::time::sleep(Duration::from_secs(30)).await;
            drop(accepted);
        });
        let request = url.as_str().into_client_request().unwrap();
        let started = std::time::Instant::now();
        let error = open_socket(
            request,
            WebSocketConfig::default(),
            Some(Connector::Plain),
            Duration::from_millis(200),
        )
        .await
        .expect_err("the handshake never completes");
        assert!(started.elapsed() < Duration::from_secs(5));
        assert!(
            matches!(&error, tokio_tungstenite::tungstenite::Error::Io(io) if io.kind() == std::io::ErrorKind::TimedOut),
            "{error}"
        );
        held.abort();
    }

    /// Shortened clocks: a heartbeat every 50 ms, a dead link after 400 ms.
    fn quick() -> LinkTiming {
        LinkTiming {
            connect: Duration::from_secs(5),
            heartbeat: Duration::from_millis(50),
            idle: Duration::from_millis(400),
            chromium_recheck: Duration::from_millis(60),
        }
    }

    async fn fake_gateway() -> (tokio::net::TcpListener, Url) {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = endpoint(&format!("ws://{}", listener.local_addr().unwrap())).unwrap();
        (listener, url)
    }

    #[tokio::test]
    async fn a_link_that_goes_silent_is_closed_and_reconnects() {
        let f = crate::workspace_memory::tests::Fixture::new().await;
        let (listener, url) = fake_gateway().await;
        // Accepts and reads the registration, then neither reads nor answers
        // (so no Pong either) and never closes: a network that died.
        let gateway = tokio::spawn(async move {
            let mut held = Vec::new();
            loop {
                let (tcp, _) = listener.accept().await.unwrap();
                let mut socket = tokio_tungstenite::accept_async(tcp).await.unwrap();
                let register = socket.next().await.unwrap().unwrap();
                assert!(
                    register
                        .into_text()
                        .unwrap()
                        .contains(r#""type":"register""#)
                );
                held.push(socket);
            }
        });
        let mut terminated = f.node.terminated();
        for attempt in 1..=2 {
            let started = std::time::Instant::now();
            let ended = tokio::time::timeout(
                Duration::from_secs(10),
                connect(&f.node, &url, &mut terminated, quick()),
            )
            .await
            .unwrap_or_else(|_| panic!("attempt {attempt} did not drop the silent link"));
            let silent_for = started.elapsed();
            assert!(!ended.registered && ended.close_code.is_none());
            assert!(
                silent_for >= Duration::from_millis(350) && silent_for < Duration::from_secs(5),
                "{silent_for:?}"
            );
            assert!(!f.node.link.is_registered());
        }
        gateway.abort();
        f.node.close().await;
    }

    #[tokio::test]
    async fn a_quiet_link_that_answers_pings_stays_up() {
        let f = crate::workspace_memory::tests::Fixture::new().await;
        let (listener, url) = fake_gateway().await;
        // Reads (so tungstenite answers each Ping with a Pong) but sends no
        // message of its own, not even a `heartbeat_ack`, as an old gateway
        // that did not answer heartbeats would.
        let (observed, mut next) = mpsc::unbounded_channel();
        let gateway = tokio::spawn(async move {
            let (tcp, _) = listener.accept().await.unwrap();
            tcp.set_nodelay(true).unwrap();
            let mut socket = tokio_tungstenite::accept_async(tcp).await.unwrap();
            let mut pings = 0;
            while let Some(Ok(message)) = socket.next().await {
                if matches!(message, Message::Ping(_)) {
                    socket.flush().await.unwrap();
                    pings += 1;
                    let _ = observed.send(pings);
                } else if matches!(message, Message::Text(_)) && pings == 0 {
                    let _ = observed.send(0);
                }
            }
            pings
        });
        let node = f.node.clone();
        let mut terminated = f.node.terminated();
        let link =
            tokio::spawn(async move { connect(&node, &url, &mut terminated, quick()).await });
        // Drive 1.5 seconds of link time, advancing only after the previous
        // ping was answered. Hold auto-advance during socket I/O; a real
        // watchdog releases it if a ping never arrives.
        assert_eq!(
            tokio::time::timeout(Duration::from_secs(5), next.recv())
                .await
                .unwrap(),
            Some(0)
        );
        tokio::time::pause();
        let (release, wait) = std::sync::mpsc::channel::<()>();
        let watchdog =
            tokio::task::spawn_blocking(move || wait.recv_timeout(Duration::from_secs(5)));
        // Cross the first deadline even when the runtime rounds it up to
        // the next millisecond.
        tokio::time::advance(Duration::from_millis(1)).await;
        for ping in 1..=30 {
            tokio::time::advance(quick().heartbeat).await;
            let mut seen = next.recv().await;
            while seen == Some(0) {
                seen = next.recv().await;
            }
            assert_eq!(seen, Some(ping));
            assert!(!link.is_finished(), "link dropped at ping {ping}");
        }
        release.send(()).unwrap();
        watchdog.await.unwrap().unwrap();
        tokio::time::resume();
        assert!(!link.is_finished(), "a healthy quiet link was dropped");
        f.node.close().await;
        let ended = tokio::time::timeout(Duration::from_secs(5), link)
            .await
            .unwrap()
            .unwrap();
        assert!(ended.close_code.is_none());
        let pings = tokio::time::timeout(Duration::from_secs(5), gateway)
            .await
            .unwrap()
            .unwrap();
        assert!(pings >= 10, "{pings} pings");
    }

    fn chromium(
        status: pirc_protocol::ChromiumStatus,
        version: Option<&str>,
    ) -> pirc_protocol::ChromiumReport {
        pirc_protocol::ChromiumReport {
            minimum: "131.0.6778.0".into(),
            version: version.map(Into::into),
            status,
        }
    }

    /// Only a change is told: the same status, or none known, sends nothing.
    #[test]
    fn a_chromium_change_is_told_once_and_the_same_status_never() {
        use pirc_protocol::ChromiumStatus::{Ok, TooOld};
        let old = chromium(TooOld, Some("120.0.6099.109"));
        let new = chromium(Ok, Some("140.0.7339.80"));
        assert_eq!(chromium_change(Some(old.clone()), &Some(old.clone())), None);
        assert_eq!(chromium_change(None, &Some(old.clone())), None);
        assert_eq!(chromium_change(None, &None), None);
        let told = |frame: Option<NodeMessage>| match frame {
            Some(NodeMessage::Heartbeat { host: Some(host) }) => host,
            other => panic!("a heartbeat with a host report expected, got {other:?}"),
        };
        let host = told(chromium_change(Some(new.clone()), &Some(old.clone())));
        assert_eq!(host.chromium, Some(new.clone()));
        assert_eq!(host.version, pirc_protocol::host::PRODUCT_VERSION);
        // A report where none was told before is a change too.
        assert_eq!(
            told(chromium_change(Some(old.clone()), &None)).chromium,
            Some(old)
        );
        assert_eq!(chromium_change(Some(new.clone()), &Some(new)), None);
    }

    /// A program that answers `--version` with `banner`, written by a
    /// short-lived `sh` so that no write descriptor of this process is open
    /// when it runs.
    fn fake_chromium(path: &std::path::Path, banner: &str) {
        use std::io::Write as _;
        let mut child = std::process::Command::new("/bin/sh")
            .args(["-c", r#"cat > "$1" && chmod 755 "$1""#, "sh"])
            .arg(path)
            .stdin(std::process::Stdio::piped())
            .spawn()
            .unwrap();
        child
            .stdin
            .take()
            .unwrap()
            .write_all(format!("#!/bin/sh\necho '{banner}'\n").as_bytes())
            .unwrap();
        assert!(child.wait().unwrap().success());
    }

    /// The host Chromium is upgraded while the node stays connected: the
    /// Gateway is told once, by a heartbeat that carries the host report,
    /// and an unchanged Chromium is never told again.
    #[tokio::test]
    async fn an_upgraded_chromium_is_told_to_a_connected_gateway_once() {
        let dir = tempfile::tempdir().unwrap();
        let program = dir.path().join("chromium");
        fake_chromium(&program, "Chromium 120.0.6099.109 built on Debian");
        let executable = program.display().to_string();
        let f = crate::workspace_memory::tests::Fixture::with_env(&[
            ("PIRC_BROWSER", "true"),
            ("PIRC_BROWSER_EXECUTABLE", &executable),
        ])
        .await;
        let (listener, url) = fake_gateway().await;
        let (frames_tx, mut frames) = mpsc::unbounded_channel::<Value>();
        // Reads every frame (so each Ping is answered) and passes it on.
        let gateway = tokio::spawn(async move {
            let (tcp, _) = listener.accept().await.unwrap();
            let mut socket = tokio_tungstenite::accept_async(tcp).await.unwrap();
            while let Some(Ok(message)) = socket.next().await {
                if let Message::Text(text) = message {
                    let _ = frames_tx.send(serde_json::from_str(&text).unwrap());
                }
            }
        });
        let node = f.node.clone();
        let mut terminated = f.node.terminated();
        // Only the probe and heartbeat need a fast clock. Use the real idle
        // limit here; this test does not simulate a silent network.
        let timing = LinkTiming {
            idle: LinkTiming::default().idle,
            ..quick()
        };
        let link = tokio::spawn(async move { connect(&node, &url, &mut terminated, timing).await });
        let register = tokio::time::timeout(Duration::from_secs(10), frames.recv())
            .await
            .unwrap()
            .unwrap();
        assert_eq!(register["type"], "register");
        assert_eq!(register["host"]["chromium"]["status"], "too_old");
        // The host reports of the heartbeats that follow.
        async fn reports(
            frames: &mut mpsc::UnboundedReceiver<Value>,
            upgraded: bool,
        ) -> Vec<Value> {
            let mut reports = Vec::new();
            let mut beats = 0;
            while beats < 10 {
                let frame = frames.recv().await.expect("link dropped");
                assert_eq!(frame["type"], "heartbeat", "{frame}");
                if let Some(host) = frame.get("host") {
                    reports.push(host.clone());
                } else if !upgraded || !reports.is_empty() {
                    beats += 1;
                }
            }
            reports
        }
        // Several re-checks and heartbeats later, nothing was told.
        let before = tokio::time::timeout(Duration::from_secs(10), reports(&mut frames, false))
            .await
            .unwrap();
        assert_eq!(before, Vec::<Value>::new());
        // The admin installs a newer Chromium (a shorter banner: the file
        // differs in size as well as in time).
        fake_chromium(&program, "Chromium 140.0.7339.80");
        let told = tokio::time::timeout(Duration::from_secs(10), reports(&mut frames, true))
            .await
            .expect("no upgrade report followed by ten heartbeats");
        assert_eq!(told.len(), 1, "{told:?}");
        assert_eq!(told[0]["chromium"]["status"], "ok");
        assert_eq!(told[0]["chromium"]["version"], "140.0.7339.80");
        assert_eq!(told[0]["version"], pirc_protocol::host::PRODUCT_VERSION);
        assert!(!link.is_finished());
        f.node.close().await;
        let _ = tokio::time::timeout(Duration::from_secs(5), link).await;
        gateway.abort();
    }

    fn register() -> NodeMessage {
        NodeMessage::Register(Registration {
            role: NodeRole::Node,
            modes: Vec::new(),
            protocol: Some(9),
            workspaces: Vec::new(),
            host: None,
            updater: None,
        })
    }

    #[tokio::test]
    async fn frames_follow_the_socket() {
        let link = LinkSender::new();
        assert!(!link.send(&NodeMessage::Heartbeat { host: None }));
        let mut first = link.open();
        assert!(link.send(&register()));
        assert!(!link.send_agent_frame(&NodeMessage::Heartbeat { host: None }));
        assert!(!link.send_inference(&NodeMessage::Heartbeat { host: None }));
        link.set_registered(first.id);
        assert!(link.is_registered());
        assert!(link.send_agent_frame(&NodeMessage::Heartbeat { host: None }));
        assert_eq!(link.buffered_amount(), 93);
        let frame = first.recv().await.unwrap();
        assert!(frame.starts_with(r#"{"type":"register""#));
        first.written(&frame);
        assert_eq!(first.recv().await.unwrap(), r#"{"type":"heartbeat"}"#);
        first.written(r#"{"type":"heartbeat"}"#);
        assert_eq!(link.buffered_amount(), 0);
        // A new socket replaces the first: its close is not the link's.
        let second = link.open();
        assert!(!link.is_registered());
        assert!(first.recv().await.is_none());
        assert!(!link.close(first.id));
        assert!(link.close(second.id));
        assert!(!link.send(&NodeMessage::Heartbeat { host: None }));
    }

    #[test]
    fn an_event_at_the_default_line_limit_fits_the_node_link_queue() {
        let message = NodeMessage::Event {
            session_id: "session".into(),
            event: json!({
                "type": "pi_event",
                "data": {"text": "x".repeat(pirc_config::DEFAULT_RPC_MAX_LINE_BYTES)},
            })
            .as_object()
            .unwrap()
            .clone(),
        };
        let len = frame(&message).len();
        assert!(len > pirc_config::DEFAULT_RPC_MAX_LINE_BYTES);
        assert!(len < pirc_protocol::NODE_FRAME_MAX_BYTES);
        let link = LinkSender::new();
        let queue = link.open();
        link.set_registered(queue.id);
        assert!(link.send(&message));
        assert_eq!(link.buffered_amount(), len);
    }

    #[test]
    fn invalid_mode_frames_revoke_instead_of_retaining_old_grants() {
        for frame in [
            serde_json::json!({"type":"modes", "modes":[{"id":"bad"}]}),
            serde_json::json!({"type":"modes", "modes":"not-a-catalog"}),
            serde_json::json!({"type":"modes"}),
        ] {
            assert!(
                matches!(gateway_message(frame), Some(GatewayMessage::Modes { modes }) if modes.is_empty())
            );
        }
        assert!(gateway_message(serde_json::json!({"type":"unknown"})).is_none());
        let mode = pirc_protocol::mode::default_work();
        assert!(
            matches!(gateway_message(serde_json::json!({"type":"modes","modes":[mode]})), Some(GatewayMessage::Modes { modes }) if modes.len() == 1)
        );
    }

    #[test]
    fn reader_answers_within_limits_pass_and_others_become_errors() {
        let end =
            |result: Value| json!({ "type": "reader_end", "requestId": "r", "result": result });
        let ok = |digest: Value| end(json!({ "ok": digest }));
        let result = |frame: Value| match gateway_message(frame) {
            Some(GatewayMessage::ReaderEnd { request_id, result }) => {
                assert_eq!(request_id, "r");
                result
            }
            other => panic!("unexpected {other:?}"),
        };
        let full = json!({
            "title": "t".repeat(DIGEST_TITLE_MAX_CHARS),
            "facts": vec!["é".repeat(DIGEST_FACT_MAX_CHARS); DIGEST_FACTS_MAX],
            "answer": "a".repeat(DIGEST_ANSWER_MAX_CHARS),
            "links": vec!["h".repeat(READER_LINK_MAX_CHARS); DIGEST_LINKS_MAX],
        });
        let kept = result(ok(full.clone())).unwrap();
        assert_eq!(kept.facts.len(), DIGEST_FACTS_MAX);
        let refused = |field: &str, value: Value| {
            let mut digest = full.clone();
            digest[field] = value;
            let error = result(ok(digest)).unwrap_err();
            assert_eq!(error.code, "reader_invalid_output", "{field}");
        };
        refused("title", json!("t".repeat(DIGEST_TITLE_MAX_CHARS + 1)));
        refused("facts", json!(vec!["f"; DIGEST_FACTS_MAX + 1]));
        refused("facts", json!(["f".repeat(DIGEST_FACT_MAX_CHARS + 1)]));
        refused("answer", json!("a".repeat(DIGEST_ANSWER_MAX_CHARS + 1)));
        refused("links", json!(vec!["https://x/"; DIGEST_LINKS_MAX + 1]));
        refused("links", json!(["h".repeat(READER_LINK_MAX_CHARS + 1)]));
        let error = result(end(json!({ "error": { "code": "reader_unavailable",
            "message": "Choose a model" } })))
        .unwrap_err();
        assert_eq!(error.code, "reader_unavailable");
        let error = result(end(json!({ "error": { "code": "c",
            "message": "m".repeat(READER_ERROR_MAX_CHARS + 1) } })))
        .unwrap_err();
        assert_eq!(error.code, "reader_invalid_output");
        let error = result(end(json!({ "error": { "code": "", "message": "m" } }))).unwrap_err();
        assert_eq!(error.code, "reader_invalid_output");
        // Without a usable id nothing can be answered: the frame is ignored.
        for id in [String::new(), "i".repeat(101)] {
            let frame = json!({ "type": "reader_end", "requestId": id,
                "result": { "ok": { "facts": [], "links": [] } } });
            assert!(gateway_message(frame).is_none());
        }
        assert!(
            gateway_message(end(json!({ "ok": { "facts": [], "links": [], "x": 1 } }))).is_none()
        );
    }

    /// A round that ended while the link was down is told again.
    #[tokio::test]
    async fn registering_sends_each_sessions_last_round_report_again() {
        let (_dir, node) = crate::app::tests::workspace_test_node().await;
        node.runners
            .keep_report("s1", serde_json::json!({ "roundId": "old" }));
        node.runners
            .keep_report("s1", serde_json::json!({ "roundId": "chk_1" }));
        let mut queue = node.link.open();
        node.link.set_registered(queue.id);
        send_kept_reports(&node);
        let sent = queue.recv().await.unwrap();
        let NodeMessage::Event { session_id, event } = serde_json::from_str(&sent).unwrap() else {
            panic!("an event was expected: {sent}");
        };
        assert_eq!(session_id, "s1");
        assert_eq!(event["type"], pirc_protocol::run_checks::EVENT);
        assert_eq!(event["data"]["roundId"], "chk_1");
        node.close().await;
    }

    #[tokio::test]
    async fn reader_answers_reach_the_waiting_read() {
        let f = crate::workspace_memory::tests::Fixture::new().await;
        // An unknown session's page is not sent: the link refuses it.
        f.node.reader.connect();
        let refused = f
            .node
            .reader
            .read(crate::reader::ReaderRequest {
                session: "no-such-session".into(),
                url: "https://example.com/".into(),
                final_url: "https://example.com/".into(),
                title: String::new(),
                text: String::new(),
                links: Vec::new(),
                question: None,
            })
            .await;
        assert_eq!(refused.unwrap_err().code, "gateway_offline");
        let waiting = f.node.reader.expect("r1");
        let mut registered = true;
        let digest = ReaderDigest {
            title: Some("T".into()),
            ..ReaderDigest::default()
        };
        for request_id in ["nobody", "r1"] {
            handle(
                &f.node,
                0,
                &mut registered,
                GatewayMessage::ReaderEnd {
                    request_id: request_id.into(),
                    result: Ok(digest.clone()),
                },
            )
            .await;
        }
        assert_eq!(waiting.await.unwrap(), Ok(digest));
        // Before registration nothing is handled.
        let unanswered = f.node.reader.expect("r2");
        let mut registered = false;
        handle(
            &f.node,
            0,
            &mut registered,
            GatewayMessage::ReaderEnd {
                request_id: "r2".into(),
                result: Ok(ReaderDigest::default()),
            },
        )
        .await;
        f.node.close().await;
        assert_eq!(
            unanswered.await.unwrap().unwrap_err().code,
            "gateway_offline",
            "the node's close answers it"
        );
    }

    /// The link the Gateway kept for the updater envelope alone takes its
    /// `updater` messages and nothing else, and the participant gets them.
    #[tokio::test]
    async fn an_update_only_link_hands_updater_frames_to_the_participant_and_does_no_work() {
        use tokio::io::{AsyncBufReadExt, BufReader};
        let (_dir, node) = crate::app::tests::workspace_test_node().await;
        let queue = node.link.open();
        let id = queue.id;
        let stream =
            tokio::net::UnixStream::connect(node.config.participant_socket.clone().unwrap())
                .await
                .unwrap();
        let mut participant = BufReader::new(stream);
        let message = || {
            GatewayMessage::Updater(pirc_protocol::UpdaterEnvelope {
                envelope: 1,
                id: "a-1".into(),
                plan: None,
                body: serde_json::json!({ "x": 1 }),
            })
        };
        let mut registered = false;
        // Before the Gateway says `update_only` the node is not registered
        // and not update-only: nothing is delivered.
        handle(&node, id, &mut registered, message()).await;
        assert!(received(&mut participant).await.is_none());
        // An envelope version this node does not speak changes nothing.
        let update_only = |envelope| GatewayMessage::UpdateOnly {
            envelope,
            node_protocol: NODE_PROTOCOL_VERSION + 1,
        };
        handle(&node, id, &mut registered, update_only(2)).await;
        assert!(!node.link.is_update_only());
        handle(&node, id, &mut registered, update_only(1)).await;
        assert!(node.link.is_update_only());
        assert!(!node.link.is_registered() && !registered);
        // Updater frames reach the participant, nothing else is handled.
        handle(&node, id, &mut registered, message()).await;
        let line = received(&mut participant).await.expect("delivered");
        let delivered: Value = serde_json::from_str(&line).unwrap();
        assert_eq!(delivered, message_frame());
        handle(
            &node,
            id,
            &mut registered,
            GatewayMessage::UpdaterRefused {
                id: Some("m".into()),
                code: "busy".into(),
            },
        )
        .await;
        let refused = received(&mut participant).await.expect("delivered");
        assert!(refused.contains(r#""code":"busy""#), "{refused}");
        handle(&node, id, &mut registered, GatewayMessage::HeartbeatAck).await;
        assert!(received(&mut participant).await.is_none());
        // A new socket starts as an ordinary link again.
        let _next = node.link.open();
        assert!(!node.link.is_update_only());
        node.close().await;

        async fn received(participant: &mut BufReader<tokio::net::UnixStream>) -> Option<String> {
            let mut line = String::new();
            tokio::time::timeout(Duration::from_millis(300), participant.read_line(&mut line))
                .await
                .ok()
                .map(|_| line)
        }

        fn message_frame() -> Value {
            serde_json::json!({ "type": "updater", "envelope": 1, "id": "a-1", "plan": null,
                "body": { "x": 1 } })
        }
    }

    struct SleepSandbox;

    impl crate::sandbox::Sandbox for SleepSandbox {
        fn check(&self) -> crate::sandbox::BoxFuture<'_, crate::sandbox::SandboxStatus> {
            Box::pin(async {
                crate::sandbox::SandboxStatus::Active {
                    description: "link mode test".into(),
                }
            })
        }

        fn prepare(
            &self,
            _: crate::sandbox::PrepareInput,
        ) -> crate::sandbox::BoxFuture<'_, crate::error::ApiResult<crate::sandbox::Prepared>>
        {
            Box::pin(async {
                Ok(crate::sandbox::Prepared::new(
                    "/bin/sh".into(),
                    vec![
                        "-c".into(),
                        format!("exec {} 30", crate::test_support::program("sleep")).into(),
                    ],
                    vec![],
                    Default::default(),
                    vec![],
                    None,
                    || {},
                ))
            })
        }

        fn prepare_readonly(
            &self,
            _: crate::sandbox::ReadonlyInput,
        ) -> crate::sandbox::BoxFuture<'_, crate::error::ApiResult<crate::sandbox::Prepared>>
        {
            Box::pin(async { Err(crate::error::ApiError::internal()) })
        }
    }

    async fn mode_fixture(extra: &[(&str, &str)]) -> crate::workspace_memory::tests::Fixture {
        let mut vars = vec![
            ("PIRC_AGENT_COMMAND", "true"),
            ("PIRC_AGENT_ARGS", r#"["rpc"]"#),
            ("PIRC_SHUTDOWN_GRACE_MS", "200"),
        ];
        vars.extend_from_slice(extra);
        crate::workspace_memory::tests::Fixture::with_env_and_sandbox(&vars, Arc::new(SleepSandbox))
            .await
    }

    async fn serve_gateway(listener: &tokio::net::TcpListener, modes_frame: Option<Value>) {
        let (tcp, _) = listener.accept().await.unwrap();
        let mut socket = tokio_tungstenite::accept_async(tcp).await.unwrap();
        let register = socket.next().await.unwrap().unwrap().into_text().unwrap();
        assert!(register.contains(r#""type":"register""#), "{register}");
        socket
            .send(Message::text(
                json!({
                    "type": "registered",
                    "nodeId": "memory-test",
                    "models": { "providers": {} },
                    "mirrors": {},
                })
                .to_string(),
            ))
            .await
            .unwrap();
        if let Some(frame) = modes_frame {
            socket.send(Message::text(frame.to_string())).await.unwrap();
        }
        socket
            .send(Message::text(
                json!({
                    "type": "request",
                    "requestId": "sync",
                    "data": {
                        "method": "GET",
                        "url": "/api/execution-fences/capabilities",
                        "user": "alice",
                    },
                })
                .to_string(),
            ))
            .await
            .unwrap();
        tokio::time::timeout(Duration::from_secs(10), async {
            while let Some(Ok(message)) = socket.next().await {
                if let Message::Text(text) = message {
                    let value: Value = serde_json::from_str(text.as_ref()).unwrap();
                    if value["type"] == "response" && value["requestId"] == "sync" {
                        return;
                    }
                }
            }
            panic!("gateway closed before the node answered the sync request");
        })
        .await
        .expect("the node answered the sync request");
        drop(socket);
    }

    async fn exchange(
        node: &Node,
        listener: &tokio::net::TcpListener,
        url: &Url,
        modes_frame: Option<Value>,
    ) {
        let mut terminated = node.terminated();
        let (ended, ()) = tokio::join!(
            async {
                tokio::time::timeout(
                    Duration::from_secs(10),
                    connect(node, url, &mut terminated, quick()),
                )
                .await
                .expect("say a link attempt ended")
            },
            serve_gateway(listener, modes_frame),
        );
        assert!(ended.registered);
    }

    fn runner_alive(node: &Node, session: &str) -> bool {
        node.runners
            .get(session)
            .is_some_and(|runner| runner.alive())
    }

    async fn start_runner(node: &Node, session: &str) {
        let runner = node.runners.ensure_for_test(session).await.unwrap();
        assert!(runner.alive());
    }

    async fn wait_stopped(node: &Node, session: &str) {
        tokio::time::timeout(Duration::from_secs(5), async {
            while runner_alive(node, session) {
                tokio::time::sleep(Duration::from_millis(10)).await;
            }
        })
        .await
        .expect("the affected runner stopped");
    }

    #[tokio::test]
    async fn halting_a_conversation_ends_its_agent_and_removes_nothing() {
        let f = mode_fixture(&[]).await;
        f.node.replace_modes(vec![f.mode.clone()]).await;
        start_runner(&f.node, &f.current).await;
        let router = crate::router::Router::new(crate::app::routes(&f.node.config));
        let halts = async |user: &str| {
            router
                .handle(
                    &f.node,
                    pirc_protocol::NodeHttpRequest {
                        method: pirc_protocol::HttpMethod::Post,
                        url: format!("/api/sessions/{}/halt", f.current),
                        user: user.into(),
                        payload: Some(json!({})),
                        body_base64: None,
                        content_type: None,
                    },
                )
                .await
                .status
        };
        assert_eq!(halts("mallory").await, 403);
        assert!(runner_alive(&f.node, &f.current));
        assert_eq!(halts("alice").await, 200);
        assert!(!runner_alive(&f.node, &f.current));
        // Asked for again when nothing runs, it is no error.
        assert_eq!(halts("alice").await, 200);
        let session = f.node.db.lock().get_session(&f.current).unwrap();
        assert!(std::path::Path::new(&session.private_session_path).exists());
        // Brought back from the trash, it works as before.
        start_runner(&f.node, &f.current).await;
    }

    #[tokio::test]
    async fn a_link_drop_keeps_the_last_mode_catalog_and_running_runner() {
        use pirc_protocol::ModeId;
        let f = mode_fixture(&[]).await;
        let directory = f.mode.clone();
        f.node.replace_modes(vec![directory.clone()]).await;
        start_runner(&f.node, &f.current).await;
        let (listener, url) = fake_gateway().await;
        exchange(&f.node, &listener, &url, None).await;
        assert_eq!(
            *f.node.modes.read().unwrap(),
            std::collections::BTreeMap::from([(ModeId::new("directory").unwrap(), directory)])
        );
        assert!(
            runner_alive(&f.node, &f.current),
            "a temporary disconnect must not stop approved work"
        );
        f.node.close().await;
    }

    #[tokio::test]
    async fn unchanged_mode_catalog_on_reconnect_keeps_running_runner() {
        use pirc_protocol::ModeId;
        let f = mode_fixture(&[]).await;
        let directory = f.mode.clone();
        f.node.replace_modes(vec![directory.clone()]).await;
        start_runner(&f.node, &f.current).await;
        let (listener, url) = fake_gateway().await;
        let frame = || json!({ "type": "modes", "modes": [directory.clone()] });
        exchange(&f.node, &listener, &url, Some(frame())).await;
        assert!(runner_alive(&f.node, &f.current));
        exchange(&f.node, &listener, &url, Some(frame())).await;
        assert_eq!(
            *f.node.modes.read().unwrap(),
            std::collections::BTreeMap::from([(ModeId::new("directory").unwrap(), directory)])
        );
        assert!(
            runner_alive(&f.node, &f.current),
            "an unchanged catalog on reconnect must leave running work alone"
        );
        f.node.close().await;
    }

    #[tokio::test]
    async fn revoked_mode_on_reconnect_stops_its_runner_and_keeps_another_running() {
        use pirc_protocol::ModeId;
        let f = mode_fixture(&[("PIRC_MODES", "directory,review")]).await;
        let mut directory = f.mode.clone();
        directory.workspace_memory = false;
        directory.project_config = false;
        let mut review = directory.clone();
        review.id = ModeId::new("review").unwrap();
        review.label = "Review".into();
        f.node
            .replace_modes(vec![directory.clone(), review.clone()])
            .await;
        let root = std::path::Path::new(f.node.env.get("HOME").unwrap());
        let review_root = root.join("review-repo");
        std::fs::create_dir(&review_root).unwrap();
        let review_session = {
            let session_dir = root.parent().unwrap().join("review-session");
            std::fs::create_dir(&session_dir).unwrap();
            pirc_agent::session_store::SessionStore::open(
                session_dir.clone(),
                review_root.to_str().unwrap(),
            )
            .unwrap();
            let db = f.node.db.lock();
            db.add_workspace(
                "review",
                "memory-test",
                "Review",
                review_root.to_str().unwrap(),
                ModeId::new("review").unwrap(),
            )
            .unwrap();
            db.create_session("review", session_dir.to_str().unwrap(), "alice")
                .unwrap()
        };
        start_runner(&f.node, &f.current).await;
        start_runner(&f.node, &review_session.id).await;
        let (listener, url) = fake_gateway().await;
        exchange(&f.node, &listener, &url, None).await;
        assert!(runner_alive(&f.node, &f.current));
        assert!(runner_alive(&f.node, &review_session.id));
        exchange(
            &f.node,
            &listener,
            &url,
            Some(json!({ "type": "modes", "modes": [review.clone()] })),
        )
        .await;
        wait_stopped(&f.node, &f.current).await;
        assert!(
            runner_alive(&f.node, &review_session.id),
            "a still-valid mode keeps running after another mode is revoked"
        );
        assert_eq!(
            *f.node.modes.read().unwrap(),
            std::collections::BTreeMap::from([(ModeId::new("review").unwrap(), review)])
        );
        f.node.close().await;
    }

    #[tokio::test]
    async fn changed_mode_definition_on_reconnect_stops_its_runner() {
        use pirc_protocol::ModeId;
        let f = mode_fixture(&[]).await;
        let mut directory = f.mode.clone();
        directory.workspace_memory = false;
        directory.project_config = false;
        f.node.replace_modes(vec![directory.clone()]).await;
        start_runner(&f.node, &f.current).await;
        let (listener, url) = fake_gateway().await;
        exchange(&f.node, &listener, &url, None).await;
        assert!(runner_alive(&f.node, &f.current));
        let mut changed = directory.clone();
        changed.body = "A changed definition with a different prompt.".into();
        changed.prompt = vec![pirc_protocol::mode::PromptSection::Body];
        changed.validate().unwrap();
        exchange(
            &f.node,
            &listener,
            &url,
            Some(json!({ "type": "modes", "modes": [changed.clone()] })),
        )
        .await;
        wait_stopped(&f.node, &f.current).await;
        assert_eq!(
            *f.node.modes.read().unwrap(),
            std::collections::BTreeMap::from([(ModeId::new("directory").unwrap(), changed)])
        );
        f.node.close().await;
    }

    #[tokio::test]
    async fn explicit_empty_and_invalid_mode_catalogs_still_fail_closed() {
        use pirc_protocol::ModeId;
        let directory = pirc_protocol::mode::default_work();
        for frame in [
            json!({ "type": "modes", "modes": [] }),
            json!({ "type": "modes", "modes": [{ "id": "bad" }] }),
            json!({ "type": "modes", "modes": [directory.clone(), directory.clone()] }),
        ] {
            let f = mode_fixture(&[]).await;
            f.node.replace_modes(vec![directory.clone()]).await;
            start_runner(&f.node, &f.current).await;
            let (listener, url) = fake_gateway().await;
            exchange(&f.node, &listener, &url, Some(frame.clone())).await;
            wait_stopped(&f.node, &f.current).await;
            assert!(
                f.node.modes.read().unwrap().is_empty(),
                "catalog must be revoked for {frame}"
            );
            assert!(
                !f.node
                    .modes
                    .read()
                    .unwrap()
                    .contains_key(&ModeId::new("directory").unwrap())
            );
            f.node.close().await;
        }
    }

    #[tokio::test]
    async fn synchronous_senders_report_a_full_link_and_can_retry_after_drain() {
        let link = LinkSender::new();
        let mut queue = link.open();
        link.set_registered(queue.id);
        let message = NodeMessage::ModelCancel {
            request_id: "x".repeat(1024 * 1024),
        };
        let mut queued = 0;
        while queued < 33 && link.send(&message) {
            queued += 1;
        }
        assert!(queued > 0 && link.buffered_amount() <= 2 * NODE_FRAME_MAX_BYTES);
        for _ in 0..queued {
            let sent = queue.recv().await.unwrap();
            queue.written(&sent);
        }
        assert!(link.send(&message));
    }

    #[tokio::test]
    async fn a_blocked_link_holds_producers_at_the_high_water_mark() {
        let link = LinkSender::new();
        let mut queue = link.open();
        link.set_registered(queue.id);
        let message = |n: usize| NodeMessage::ModelCancel {
            request_id: format!("{n:03}{}", "x".repeat(256 * 1024)),
        };
        let producing = tokio::spawn({
            let link = link.clone();
            async move {
                for n in 0..64 {
                    link.wait_for_room().await;
                    assert!(link.send(&message(n)));
                }
            }
        });
        link.wait_until_throttled().await;
        let queued = link.buffered_amount();
        assert!(
            queued <= OUTBOUND_HIGH_WATER_BYTES + frame(&message(0)).len(),
            "{queued} bytes queued"
        );
        assert!(!producing.is_finished());
        for n in 0..64 {
            let sent = queue.recv().await.unwrap();
            assert_eq!(sent, frame(&message(n)));
            queue.written(&sent);
        }
        producing.await.unwrap();
    }

    #[tokio::test]
    async fn a_response_waits_for_room_and_a_closed_link_releases_waiters() {
        use futures_util::FutureExt;

        let link = LinkSender::new();
        let mut queue = link.open();
        link.set_registered(queue.id);
        let id = queue.id;
        assert!(link.send(&NodeMessage::ModelCancel {
            request_id: "x".repeat(OUTBOUND_HIGH_WATER_BYTES),
        }));
        let data = NodeHttpResponse {
            status: 204,
            body: None,
        };
        let mut answer = std::pin::pin!(link.send_response(id, "r", &data, false));
        assert!(answer.as_mut().now_or_never().is_none());
        let sent = queue.recv().await.unwrap();
        queue.written(&sent);
        assert!(answer.await);

        assert!(link.send(&NodeMessage::ModelCancel {
            request_id: "y".repeat(OUTBOUND_HIGH_WATER_BYTES),
        }));
        let mut waiting = std::pin::pin!(link.wait_for_room());
        assert!(waiting.as_mut().now_or_never().is_none());
        link.close(id);
        tokio::time::timeout(Duration::from_secs(5), waiting)
            .await
            .expect("released");
    }

    #[test]
    fn inference_respects_the_backlog() {
        let link = LinkSender::new();
        let queue = link.open();
        link.set_registered(queue.id);
        let big = NodeMessage::ModelCancel {
            request_id: "x".repeat(INFERENCE_BUFFER_MAX_BYTES - 40),
        };
        assert!(link.send_inference(&big));
        assert!(!link.send_inference(&NodeMessage::ModelCancel {
            request_id: "y".repeat(100)
        }));
        let huge = NodeMessage::ModelCancel {
            request_id: "z".repeat(NODE_FRAME_MAX_BYTES),
        };
        assert!(!link.send_agent_frame(&huge));
        drop(queue);
        assert!(!link.send(&NodeMessage::Heartbeat { host: None }));
    }

    #[tokio::test]
    async fn an_answer_over_the_frame_limit_becomes_a_413_and_the_link_continues() {
        let id = "request-\"quoted\"";
        let response = |id: &str, status: u16, body: Option<Value>| NodeMessage::Response {
            request_id: id.to_owned(),
            data: NodeHttpResponse { status, body },
        };
        let parse = |sent: &str| match serde_json::from_str::<NodeMessage>(sent).unwrap() {
            NodeMessage::Response { request_id, data } => (request_id, data),
            other => panic!("a response was expected, got {other:?}"),
        };
        // The whole frame, with its envelope and request id escaping, must fit.
        let empty = response(id, 200, Some(Value::String(String::new())));
        let room = NODE_FRAME_MAX_BYTES - frame(&empty).len();
        let fits = response(id, 200, Some(Value::String("x".repeat(room))));
        assert_eq!(frame(&fits).len(), NODE_FRAME_MAX_BYTES);

        let link = LinkSender::new();
        let mut queue = link.open();
        link.set_registered(queue.id);
        assert!(link.send(&fits));
        let sent = queue.recv().await.unwrap();
        assert_eq!(sent.len(), NODE_FRAME_MAX_BYTES);
        let (got, data) = parse(&sent);
        assert_eq!((got.as_str(), data.status), (id, 200));
        assert_eq!(
            data.body.as_ref().and_then(Value::as_str).map(str::len),
            Some(room)
        );
        queue.written(&sent);

        let over = response(id, 200, Some(Value::String("x".repeat(room + 1))));
        assert_eq!(frame(&over).len(), NODE_FRAME_MAX_BYTES + 1);
        assert!(link.send(&over));
        let sent = queue.recv().await.unwrap();
        assert!(sent.len() < 1024, "{} bytes answer", sent.len());
        let (got, data) = parse(&sent);
        assert_eq!((got.as_str(), data.status), (id, 413));
        assert_eq!(
            data.body,
            Some(
                ApiError::new(
                    413,
                    "payload_too_large",
                    "Response exceeds the 16 MiB node frame limit",
                )
                .body()
            )
        );
        queue.written(&sent);

        // A pathological request id cannot make the error frame too large.
        let huge = response(&"r".repeat(NODE_FRAME_MAX_BYTES), 200, Some(Value::Null));
        assert!(!link.send(&huge));
        assert!(link.send(&response("next", 204, None)));
        let sent = queue.recv().await.unwrap();
        let (got, data) = parse(&sent);
        assert_eq!((got.as_str(), data.status, data.body), ("next", 204, None));
        queue.written(&sent);
        assert_eq!(link.buffered_amount(), 0);
    }

    #[test]
    fn snapshot_chunk_opt_in_is_only_the_gateway_snapshot_read() {
        let request = |method, url: &str| NodeHttpRequest {
            method,
            url: url.to_owned(),
            user: "u".to_owned(),
            payload: None,
            body_base64: None,
            content_type: None,
        };
        assert!(snapshot_chunks_allowed(&request(
            HttpMethod::Get,
            "/api/sessions/s/snapshot?pircChunked=1"
        )));
        assert!(snapshot_chunks_allowed(&request(
            HttpMethod::Get,
            "/api/sessions/s/snapshot?x=1&pircChunked=1"
        )));
        for (method, url) in [
            (HttpMethod::Get, "/api/sessions/s/snapshot"),
            (HttpMethod::Get, "/api/sessions/s/snapshot?pircChunked=2"),
            (HttpMethod::Post, "/api/sessions/s/snapshot?pircChunked=1"),
            (HttpMethod::Get, "/api/sessions/s/messages?pircChunked=1"),
            (HttpMethod::Get, "/api/sessions//snapshot?pircChunked=1"),
        ] {
            assert!(!snapshot_chunks_allowed(&request(method, url)), "{url}");
        }
        assert_eq!(snapshot_chunk_count(0), None);
        assert_eq!(snapshot_chunk_count(5 * 1024 * 1024), Some(40));
        assert_eq!(snapshot_chunk_count(NODE_FRAME_MAX_BYTES), Some(128));
        assert_eq!(snapshot_chunk_count(SNAPSHOT_CHUNK_MAX_BYTES), Some(128));
        assert_eq!(snapshot_chunk_count(SNAPSHOT_CHUNK_MAX_BYTES + 1), None);
    }

    #[tokio::test]
    async fn opted_in_oversized_responses_are_chunked_and_old_callers_get_413() {
        let oversized = NodeHttpResponse {
            status: 200,
            body: Some(Value::String("x".repeat(NODE_FRAME_MAX_BYTES))),
        };
        let expected_bytes = serde_json::to_string(&oversized).unwrap().into_bytes();
        let expected_count = expected_bytes
            .len()
            .div_ceil(snapshot_part_bytes(expected_bytes.len()))
            as u32;
        assert!(expected_count > 1);

        let small = NodeHttpResponse {
            status: 200,
            body: Some(serde_json::json!({"ok": true})),
        };
        let id_json = serde_json::to_string("small").unwrap();
        let data_json = serde_json::to_string(&small).unwrap();
        assert_eq!(
            response_frame_from_parts(&id_json, &data_json),
            frame(&NodeMessage::Response {
                request_id: "small".to_owned(),
                data: small.clone(),
            })
        );

        let link = LinkSender::new();
        let mut queue = link.open();
        link.set_registered(queue.id);

        // A normal (non-opted-in) caller gets the isolated 413, not chunks.
        assert!(
            link.send_response(queue.id, "legacy", &oversized, false)
                .await
        );
        let sent = queue.recv().await.unwrap();
        let NodeMessage::Response { request_id, data } = serde_json::from_str(&sent).unwrap()
        else {
            panic!("a response was expected");
        };
        assert_eq!(request_id, "legacy");
        assert_eq!(data.status, 413);
        assert_eq!(
            data.body,
            Some(
                ApiError::new(
                    413,
                    "payload_too_large",
                    "Response exceeds the 16 MiB node frame limit",
                )
                .body()
            )
        );
        assert!(sent.len() < 1024);
        queue.written(&sent);

        // A small opted-in snapshot stays one ordinary response.
        assert!(link.send_response(queue.id, "small", &small, true).await);
        let sent = queue.recv().await.unwrap();
        let NodeMessage::Response { data, .. } = serde_json::from_str(&sent).unwrap() else {
            panic!("a response was expected");
        };
        assert_eq!(data, small);
        queue.written(&sent);

        // An oversized opted-in snapshot becomes ordered bounded parts.
        assert!(
            link.send_response(queue.id, "snapshot", &oversized, true)
                .await
        );
        assert!(link.chunk_inflight_amount() > 0);
        let mut received = Vec::new();
        let mut expected_index = 0;
        while received.len() < expected_bytes.len() {
            let sent = queue.recv().await.unwrap();
            assert!(sent.len() <= NODE_FRAME_MAX_BYTES, "{}", sent.len());
            let NodeMessage::Response { request_id, data } = serde_json::from_str(&sent).unwrap()
            else {
                panic!("a response was expected");
            };
            assert_eq!(request_id, "snapshot");
            assert_eq!(data.status, 200);
            let mut body = data.body.unwrap();
            let marker = body
                .as_object_mut()
                .unwrap()
                .remove(SNAPSHOT_CHUNK_FIELD)
                .unwrap();
            let part: SnapshotChunkPart = serde_json::from_value(marker).unwrap();
            assert_eq!(part.index, expected_index);
            assert_eq!(part.count, expected_count);
            assert_eq!(part.total_bytes, expected_bytes.len() as u64);
            received.extend(STANDARD.decode(part.data_base64).unwrap());
            expected_index += 1;
            queue.written(&sent);
        }
        assert_eq!(expected_index, expected_count);
        assert_eq!(received, expected_bytes);
        let decoded: NodeHttpResponse = serde_json::from_slice(&received).unwrap();
        assert_eq!(decoded, oversized);
        assert_eq!(link.buffered_amount(), 0);
        assert_eq!(link.chunk_inflight_amount(), 0);
    }

    /// At 1 Mbit/s each part of a 5 MB snapshot passes in little over a
    /// second, so a heartbeat is never held up for long.
    #[tokio::test]
    async fn a_large_snapshot_goes_in_parts_a_slow_link_passes_quickly() {
        let snapshot = NodeHttpResponse {
            status: 200,
            body: Some(Value::String("x".repeat(5 * 1024 * 1024))),
        };
        let link = LinkSender::new();
        let mut queue = link.open();
        link.set_registered(queue.id);
        assert!(link.send_response(queue.id, "s", &snapshot, true).await);
        let mut parts = 0;
        while link.chunk_inflight_amount() > 0 {
            let sent = queue.recv().await.unwrap();
            assert!(sent.len() < 200_000, "{}", sent.len());
            queue.written(&sent);
            parts += 1;
        }
        assert_eq!(parts, 41);
    }

    #[tokio::test]
    async fn a_slow_socket_bounds_chunk_batches_per_request() {
        let oversized = NodeHttpResponse {
            status: 200,
            body: Some(Value::String("x".repeat(NODE_FRAME_MAX_BYTES))),
        };
        let expected_bytes = serde_json::to_string(&oversized).unwrap().len();
        let expected_count = expected_bytes.div_ceil(snapshot_part_bytes(expected_bytes));
        let link = LinkSender::new();
        let mut queue = link.open();
        link.set_registered(queue.id);
        let mut accepted_batches = 0;
        loop {
            let before = link.buffered_amount();
            assert!(link.send_response(queue.id, "slow", &oversized, true).await);
            let added = link.buffered_amount().saturating_sub(before);
            if added < 1024 {
                assert!(accepted_batches > 0, "pressure on the first batch");
                break;
            }
            accepted_batches += 1;
            assert!(accepted_batches <= 10, "unbounded chunk batches");
            assert!(added > NODE_FRAME_MAX_BYTES / 2);
        }
        // The pressure refusal is an ordinary frame, so it is written ahead of
        // the accepted chunk frames; the link stays open for both.
        let frame = queue.recv().await.unwrap();
        assert!(frame.len() < 1024);
        let NodeMessage::Response { request_id, data } = serde_json::from_str(&frame).unwrap()
        else {
            panic!("a response was expected");
        };
        assert_eq!(request_id, "slow");
        assert_eq!(data.status, 429);
        assert_eq!(
            data.body,
            Some(ApiError::new(429, "too_many_requests", SNAPSHOT_PRESSURE_MESSAGE).body())
        );
        queue.written(&frame);
        for _ in 0..accepted_batches * expected_count {
            let frame = queue.recv().await.unwrap();
            assert!(frame.len() <= NODE_FRAME_MAX_BYTES);
            queue.written(&frame);
        }
        assert_eq!(link.chunk_inflight_amount(), 0);
        assert_eq!(link.buffered_amount(), 0);
        assert!(link.is_registered());
    }

    #[tokio::test]
    async fn responses_from_a_replaced_link_never_reach_the_new_socket() {
        let data = NodeHttpResponse {
            status: 200,
            body: Some(serde_json::json!({"ok": true})),
        };
        let link = LinkSender::new();
        let first = link.open();
        let first_id = first.id;
        let permit = link.begin_snapshot_request(first_id).unwrap();
        link.close(first_id);
        let mut second = link.open();
        let second_id = second.id;
        assert!(!link.send_response(first_id, "old", &data, true).await);
        assert!(
            tokio::time::timeout(Duration::from_millis(50), second.recv())
                .await
                .is_err(),
            "the old link's answer reached the replacement"
        );
        drop(permit);
        assert!(link.send_response(second_id, "new", &data, false).await);
        let frame = second.recv().await.unwrap();
        let NodeMessage::Response { request_id, .. } = serde_json::from_str(&frame).unwrap() else {
            panic!("a response was expected");
        };
        assert_eq!(request_id, "new");
    }

    #[tokio::test]
    async fn chunk_backlog_does_not_block_inference_controls() {
        let oversized = NodeHttpResponse {
            status: 200,
            body: Some(Value::String("x".repeat(NODE_FRAME_MAX_BYTES))),
        };
        let link = LinkSender::new();
        let mut queue = link.open();
        link.set_registered(queue.id);
        assert!(
            link.send_response(queue.id, "snapshot", &oversized, true)
                .await
        );
        // One chunked snapshot already exceeds the 16 MiB inference window in
        // total queued bytes, but ordinary inference admission ignores chunks.
        assert!(link.chunk_inflight_amount() > INFERENCE_BUFFER_MAX_BYTES);
        let cancel_message = NodeMessage::ModelCancel {
            request_id: "cancel".into(),
        };
        assert!(link.send_inference(&cancel_message));
        let start_message: NodeMessage = serde_json::from_value(serde_json::json!({
            "type": "model_start",
            "requestId": "start",
            "session": "s",
            "request": {
                "providerName": "fake",
                "modelId": "m",
                "systemPrompt": "",
                "messages": [],
                "tools": [],
                "thinking": "off",
                "sessionId": "s",
            },
        }))
        .unwrap();
        assert!(link.send_inference(&start_message));
        // Genuine ordinary congestion still refuses as before.
        let next_message = NodeMessage::ModelCancel {
            request_id: "one-more".into(),
        };
        let used = frame(&cancel_message).len() + frame(&start_message).len();
        let next_len = frame(&next_message).len();
        let overhead = frame(&NodeMessage::ModelCancel {
            request_id: String::new(),
        })
        .len();
        let big_len = INFERENCE_BUFFER_MAX_BYTES - next_len + 1 - used;
        let big = NodeMessage::ModelCancel {
            request_id: "x".repeat(big_len - overhead),
        };
        assert!(link.send_inference(&big));
        assert!(!link.send_inference(&next_message));
        // Normal controls are prioritized ahead of the queued snapshot parts.
        let cancel = queue.recv().await.unwrap();
        assert!(cancel.starts_with(r#"{"type":"model_cancel""#), "{cancel}");
        assert!(cancel.contains(r#""cancel""#), "{cancel}");
        let start = queue.recv().await.unwrap();
        assert!(start.starts_with(r#"{"type":"model_start""#), "{start}");
        let big = queue.recv().await.unwrap();
        assert!(
            big.starts_with(r#"{"type":"model_cancel""#),
            "{}",
            &big[..80]
        );
        queue.written(&cancel);
        queue.written(&start);
        queue.written(&big);
    }

    #[tokio::test]
    async fn a_snapshot_part_does_not_overtake_an_earlier_event() {
        let oversized = NodeHttpResponse {
            status: 200,
            body: Some(Value::String("x".repeat(NODE_FRAME_MAX_BYTES))),
        };
        let link = LinkSender::new();
        let mut queue = link.open();
        link.set_registered(queue.id);
        let cancel = |id: usize| NodeMessage::ModelCancel {
            request_id: id.to_string(),
        };
        for id in 0..40 {
            assert!(link.send(&cancel(id)));
        }
        assert!(
            link.send_response(queue.id, "snapshot", &oversized, true)
                .await
        );
        assert!(link.send(&cancel(40)));
        for id in 0..40 {
            assert_eq!(queue.recv().await.unwrap(), frame(&cancel(id)));
        }
        // With all of them written, the parts may go ahead of later frames.
        let next = queue.recv().await.unwrap();
        assert!(next.starts_with(r#"{"type":"response""#), "{}", &next[..40]);
    }

    #[tokio::test]
    async fn cancelling_send_response_mid_send_releases_its_reservation() {
        let oversized = NodeHttpResponse {
            status: 200,
            body: Some(Value::String("x".repeat(NODE_FRAME_MAX_BYTES))),
        };
        let link = LinkSender::new();
        let mut queue = link.open();
        link.set_registered(queue.id);
        let mut send = Box::pin(link.send_response(queue.id, "cancel", &oversized, true));
        let mut polled = false;
        std::future::poll_fn(|cx| {
            assert!(!polled);
            assert!(std::future::Future::poll(send.as_mut(), cx).is_pending());
            polled = true;
            std::task::Poll::Ready(())
        })
        .await;
        // The first part was queued and the future is suspended at its yield.
        let queued = link.chunk_inflight_amount();
        assert!(queued > 0);
        drop(send);
        let first = queue.recv().await.unwrap();
        assert!(link.chunk_inflight_amount() > 0);
        queue.written(&first);
        assert_eq!(link.chunk_inflight_amount(), 0);
        assert_eq!(link.buffered_amount(), 0);
    }

    #[test]
    fn snapshot_requests_are_bounded_and_tied_to_the_current_link() {
        let link = LinkSender::new();
        let first = link.open();
        let first_id = first.id;
        let one = link.begin_snapshot_request(first_id).unwrap();
        let two = link.begin_snapshot_request(first_id).unwrap();
        assert!(link.begin_snapshot_request(first_id).is_none());
        drop(one);
        let three = link.begin_snapshot_request(first_id).unwrap();
        drop(two);
        drop(three);
        let second = link.open();
        assert!(link.begin_snapshot_request(first_id).is_none());
        assert!(link.begin_snapshot_request(second.id).is_some());
    }
}
