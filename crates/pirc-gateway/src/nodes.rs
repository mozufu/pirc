//! Connected nodes (`apps/gateway/src/daemon/nodes.ts`): registration and
//! heartbeats on `/node/connect`, request/response correlation for relayed
//! browser requests, relayed terminal and browser streams, agent requests
//! and multiplexed inference.
//!
//! What the TS registry reported through callbacks (`onRegister`,
//! `onEvent`, ...) goes to the [`App`] methods in `node_events.rs`. The
//! registry's lock is never held while they run.

use std::collections::{BTreeSet, HashMap, HashSet};
use std::sync::atomic::{AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use axum::extract::ws::WebSocket;
use base64::Engine as _;
use base64::engine::general_purpose::STANDARD;
use pirc_protocol::{
    AssistantDelta, AssistantMessage, HttpMethod, InferenceRequest, Message, NODE_FRAME_MAX_BYTES,
    NODE_PROTOCOL_VERSION, NodeHttpRequest, NodeHttpResponse, NodeMessage, NodeRole,
    PROTOCOL_MISMATCH_CLOSE, RegisteredWorkspace, Registration, SNAPSHOT_CHUNK_BYTES,
    SNAPSHOT_CHUNK_FIELD, SNAPSHOT_CHUNK_MAX_BYTES, SNAPSHOT_CHUNK_MAX_PARTS,
    SNAPSHOT_CHUNK_MAX_REASSEMBLY_BYTES, SnapshotChunkPart, UpdaterEnvelope, UpdaterSupport, Usage,
    is_inference_progress, updater::ACCEPTED_ENVELOPE_VERSIONS,
};
use serde::Serialize;
use serde_json::{Value, json};
use subtle::ConstantTimeEq;
use tokio::sync::{mpsc, oneshot};

use crate::app::{App, AppState};
use crate::error::{ApiError, ApiResult};
use crate::util::{now_ms, uuid};
use crate::ws::{Outbox, Received, receive};

/// Preserve the legacy ACK shape except for a bounded, endpoint-specific quota hint.
pub(crate) fn mirror_ack(key: &str, offset: u64, end: u64, result: ApiResult<u64>) -> Value {
    let rejected = result
        .as_ref()
        .err()
        .is_some_and(|e| e.code == "memory_mirror_quota_exceeded");
    let mut ack =
        json!({"type":"memory_mirror_ack","ledgerKey":key,"watermark":result.unwrap_or(offset)});
    if rejected {
        ack["rejectedEnd"] = json!(end);
    }
    ack
}

/// Nodes whose updater messages may be in flight to the coordinator at
/// once, each with one message. A participant asks and waits for the answer
/// (the coordinator speaks only when asked), so more than one message of a
/// node in flight is a misbehaving participant, and a handful of nodes
/// updating together is the real load: the relay needs no queue, and a
/// message that finds the allowance used is refused as `busy`, which its
/// sender retries.
pub const MAX_RELAYS: usize = 8;
/// A node's participant is present while the coordinator answered a message
/// of it this recently: it asks every 20 seconds when idle, so a few missed
/// messages (the Gateway restarting) do not make it absent.
pub const PARTICIPANT_PRESENT_MS: i64 = 90_000;
/// Requests waiting on one node; each node has its own allowance, so a
/// busy or stalled node cannot starve the others (security audit L7).
const MAX_PENDING_REQUESTS: usize = 100;
const MAX_PENDING_REGISTRATIONS: usize = 100;
/// Terminal and browser-view streams open on one node.
const MAX_TERMINAL_STREAMS: usize = 64;
/// Agent requests the gateway works on at once for one node.
const MAX_AGENT_REQUESTS: usize = 32;
const REQUEST_TIMEOUT: Duration = Duration::from_secs(30);
/// Largest browser→node relayed message: terminal input and browser-view input.
pub const TERMINAL_MESSAGE_MAX_BYTES: usize = 1024 * 1024;
pub const BROWSER_MESSAGE_MAX_BYTES: usize = 64 * 1024;
/// Bytes queued on a node link before further sends fail (their sender, not the link).
const NODE_SEND_BUFFER_MAX_BYTES: usize = 4 * NODE_FRAME_MAX_BYTES;
/// Reserve one small detach frame per admitted stream, even behind a congested link.
const STREAM_CLOSE_RESERVE_BYTES: usize = MAX_TERMINAL_STREAMS * 256;

pub const INFERENCE_REQUEST_MAX_BYTES: usize = 8 * 1024 * 1024;
pub const INFERENCE_BUFFER_MAX_BYTES: usize = 16 * 1024 * 1024;
pub const INFERENCE_STREAM_MAX_BYTES: usize = 256 * 1024 * 1024;
pub const INFERENCE_MAX_REQUESTS: usize = 32;
const INFERENCE_MAX_TOTAL: usize = 128;
/// How long an agent's model request may go without genuine stream progress.
pub const INFERENCE_TIMEOUT: Duration = Duration::from_secs(10 * 60);

/// `area.action` operations agents may ask the gateway for.
pub const AGENT_OP_MAX_LENGTH: usize = 64;
pub const AGENT_REQUEST_MAX_BYTES: usize = 65_536;

/// Why a frame was not sent.
/// How long a refused second machine is shown after its last attempt.
const DUPLICATE_SHOWN: Duration = Duration::from_secs(30);
/// How long the connected link of a duplicated identity has to answer.
/// Longer than a node's heartbeat interval.
const PROBE_WAIT: Duration = Duration::from_secs(20);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum SendFailure {
    TooLarge,
    Backpressure,
    Failed,
}

/// One WebSocket connection of a node.
pub struct Link {
    id: u64,
    outbox: Arc<Outbox>,
}

impl Link {
    /// Send one frame. A frame the node would reject (over its frame limit:
    /// it would close the whole link) or one that would pile up behind a
    /// stalled link fails only its sender.
    fn send(&self, frame: &Value, reserve: usize) -> Result<(), SendFailure> {
        self.send_text(frame.to_string(), reserve)
    }

    /// [`Self::send`] of a frame serialized by the caller, which holds a lock
    /// too many wait on to serialize a large one under it.
    fn send_text(&self, text: String, reserve: usize) -> Result<(), SendFailure> {
        if text.len() > NODE_FRAME_MAX_BYTES {
            return Err(SendFailure::TooLarge);
        }
        if self.outbox.buffered() + text.len() > NODE_SEND_BUFFER_MAX_BYTES + reserve {
            return Err(SendFailure::Backpressure);
        }
        if self.outbox.send(text) {
            Ok(())
        } else {
            Err(SendFailure::Failed)
        }
    }

    pub fn close(&self, code: u16, reason: &str) {
        self.outbox.close(code, reason);
    }

    /// Send a frame of the updater relay (at most
    /// [`pirc_protocol::updater::ENVELOPE_MAX_BYTES`]); false when the link
    /// is closed or has too much waiting.
    pub(crate) fn send_relayed(&self, frame: &Value) -> bool {
        self.outbox.is_open() && self.send(frame, 0).is_ok()
    }

    /// A link with no socket behind it; what it is sent queues in the
    /// returned receiver.
    #[cfg(test)]
    pub(crate) fn detached(
        id: u64,
    ) -> (
        Arc<Self>,
        tokio::sync::mpsc::UnboundedReceiver<crate::ws::Outgoing>,
    ) {
        let (outbox, receiver) = Outbox::detached();
        (Arc::new(Self { id, outbox }), receiver)
    }
}

/// In-process identity of one registered connection, never a reusable Node ID.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) struct NodeConnection(u64);

/// Raised only before a request is queued on the link (see `correlated_request`).
fn connection_changed() -> ApiError {
    ApiError::new(
        409,
        "node_connection_changed",
        "The Node reconnected; check the saved operation before continuing",
    )
    .unsent()
}

/// A registered node as `/api/nodes` lists it.
#[derive(Clone, Debug)]
pub struct ConnectedNode {
    pub id: String,
    pub role: NodeRole,
    pub modes: Vec<pirc_protocol::ModeId>,
    pub workspaces: Vec<RegisteredWorkspace>,
    pub connected_at: i64,
    pub last_seen_at: i64,
    /// What the node reported about itself when it registered; `None` shows
    /// as "version unknown" and never counts as up to date.
    pub host: Option<pirc_protocol::HostReport>,
    /// The updater envelope versions it announced when it registered (P69);
    /// `None` from a node before 0.11.0.
    pub updater: Option<UpdaterSupport>,
    /// The node's whole answer for each workspace added through
    /// `POST /api/workspaces` since it registered, by id: the TS gateway
    /// listed that answer as it was (with `canonicalPath`, `defaults` and
    /// `hostId`), and registered workspaces with their frame's fields only.
    pub added: HashMap<String, Value>,
}

impl Serialize for ConnectedNode {
    fn serialize<S: serde::Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        use serde::ser::SerializeStruct;
        let workspaces: Vec<Value> = self
            .workspaces
            .iter()
            .map(|workspace| {
                let mut value = match self.added.get(&workspace.id) {
                    Some(raw) => raw.clone(),
                    None => serde_json::to_value(workspace).unwrap_or(Value::Null),
                };
                // The memory ledger key is between the node and the Gateway.
                if let Some(object) = value.as_object_mut() {
                    object.remove("ledgerKey");
                }
                value
            })
            .collect();
        let mut node = serializer.serialize_struct("ConnectedNode", 7)?;
        node.serialize_field("id", &self.id)?;
        node.serialize_field("role", &self.role)?;
        // The mode ids this node accepts (`PIRC_MODES`), for create dialogs.
        node.serialize_field("modes", &self.modes)?;
        node.serialize_field("workspaces", &workspaces)?;
        node.serialize_field("connectedAt", &self.connected_at)?;
        node.serialize_field("lastSeenAt", &self.last_seen_at)?;
        // Which machine it runs on (P77): an opaque hash, so a client can
        // tell that two nodes share one. Left out when the node sent none.
        if let Some(machine) = self.host.as_ref().and_then(|host| host.machine.as_ref()) {
            node.serialize_field("machine", machine)?;
        }
        node.end()
    }
}

/// What `/api/nodes` keeps of a node that registered since the Gateway
/// started and is not connected now (P77). In memory only: a Gateway restart
/// forgets it, and the node is known again when it reconnects.
#[derive(Clone, Debug)]
pub struct OfflineNode {
    pub id: String,
    pub role: NodeRole,
    /// The machine hash it registered with ([`ConnectedNode`]); `None` when
    /// it sent none.
    pub machine: Option<String>,
    /// When the Gateway last heard from it (ms).
    pub last_seen_at: i64,
}

impl OfflineNode {
    fn of(node: &ConnectedNode) -> Self {
        Self {
            id: node.id.clone(),
            role: node.role,
            machine: node.host.as_ref().and_then(|host| host.machine.clone()),
            last_seen_at: node.last_seen_at,
        }
    }
}

impl Serialize for OfflineNode {
    /// Only what is still true of a node that is not connected: it has no
    /// modes, workspaces or connection time to list.
    fn serialize<S: serde::Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        use serde::ser::SerializeStruct;
        let mut node = serializer.serialize_struct("OfflineNode", 5)?;
        node.serialize_field("id", &self.id)?;
        node.serialize_field("role", &self.role)?;
        node.serialize_field("online", &false)?;
        node.serialize_field("lastSeenAt", &self.last_seen_at)?;
        if let Some(machine) = &self.machine {
            node.serialize_field("machine", machine)?;
        }
        node.end()
    }
}

/// The browser side of a relayed terminal or browser stream.
pub trait StreamHandlers: Send + Sync {
    fn on_frame(&self, frame: Value);
    fn on_close(&self, code: u16, reason: &str);
}

struct Connection {
    link: Arc<Link>,
    node: ConnectedNode,
}

struct UpdateOnlyConnection {
    link: Arc<Link>,
    node: UpdateOnlyNode,
}

/// A node on an update-only link, as the updates page lists it.
#[derive(Clone, Debug)]
pub struct UpdateOnlyNode {
    pub id: String,
    pub role: Option<NodeRole>,
    pub host: Option<pirc_protocol::HostReport>,
    /// The node protocol it registered with.
    pub protocol: Option<i64>,
    pub updater: UpdaterSupport,
    pub connected_at: i64,
    pub last_seen_at: i64,
}

/// A node the Gateway closed for its node protocol: nothing could be done for
/// it but to say that it needs updating by hand.
#[derive(Clone, Debug)]
pub struct RefusedNode {
    pub id: String,
    pub role: Option<NodeRole>,
    pub host: Option<pirc_protocol::HostReport>,
    pub protocol: Option<i64>,
    /// What it announced, if anything: no version the Gateway accepts.
    pub updater: Option<UpdaterSupport>,
    pub refused_at: i64,
}

struct Pending {
    node_id: String,
    link_id: u64,
    reply: oneshot::Sender<ApiResult<NodeHttpResponse>>,
    /// Present only for the Gateway's opted-in session snapshot request.
    chunks: Option<ChunkTarget>,
    /// When the request was sent, or its last part arrived.
    heard: tokio::time::Instant,
}

enum ChunkTarget {
    Empty,
    Active {
        parts: mpsc::Sender<SnapshotChunkPart>,
        count: u32,
        total_bytes: usize,
        next: u32,
        queued_base64: usize,
        max_base64: usize,
    },
}

/// Aggregate reassembly reservation owned by one chunk worker until it exits.
struct ChunkBudgetGuard {
    used: Arc<AtomicUsize>,
    bytes: usize,
}

impl Drop for ChunkBudgetGuard {
    fn drop(&mut self) {
        release_atomic(&self.used, self.bytes);
    }
}

struct ChunkProgress {
    _budget: ChunkBudgetGuard,
    state: ChunkProgressState,
}

enum ChunkProgressState {
    Empty,
    Receiving {
        count: u32,
        total_bytes: usize,
        next: u32,
        buffer: Vec<u8>,
    },
}

struct Stream {
    node_id: String,
    link: Arc<Link>,
    handlers: Arc<dyn StreamHandlers>,
}

/// A running inference request. A stop or link loss asks it to stop through
/// `stop`, so that [`run_charged`] settles its charge; the task is not
/// aborted, so it always gets to record usage it already reported.
struct Running {
    node_id: String,
    stop: tokio::sync::watch::Sender<bool>,
}

/// A reader run ([`start_reader`]). The node's
/// [`NodeMessage::ReaderCancel`] and link loss stop an unclaimed run through
/// `stop`, so that its charge is settled ([`run_charged`]) and nothing from
/// it is kept. Once claimed, the entry stays until its answer is queued.
struct RunningRead {
    node_id: String,
    stop: tokio::sync::watch::Sender<bool>,
    claimed: bool,
}

#[derive(Default)]
struct State {
    connections: HashMap<String, Connection>,
    /// Every node that registered since the Gateway started, by id, as it
    /// last was while connected (P77). The ones not in `connections` are
    /// listed offline.
    seen: HashMap<String, OfflineNode>,
    /// When each node's link was last lost, until it registers again.
    lost: HashMap<String, Instant>,
    #[cfg(test)]
    test_connections: HashMap<String, ConnectedNode>,
    #[cfg(test)]
    test_connection_ids: HashMap<String, NodeConnection>,
    #[cfg(test)]
    test_request: Option<Arc<dyn Fn(NodeHttpRequest) -> ApiResult<NodeHttpResponse> + Send + Sync>>,
    pending_registrations: usize,
    /// Links of nodes whose node protocol differs from this Gateway's, kept
    /// open for the updater envelope alone (P69). Never in `connections`:
    /// nothing is dispatched to them.
    update_only: HashMap<String, UpdateOnlyConnection>,
    /// Nodes closed for a node protocol the Gateway could not serve, kept to
    /// name them on the updates page as needing a manual update.
    refused: HashMap<String, RefusedNode>,
    /// When a second machine was last refused for using a connected node's
    /// identity.
    duplicates: HashMap<String, Instant>,
    /// Nodes with a message in flight to the coordinator; see
    /// [`crate::updates::relay`].
    relaying: HashSet<String>,
    /// When the coordinator last answered a message of a node's
    /// participant (ms): the node has an updater on its host that takes part
    /// in plans (P48, P66).
    participants: HashMap<String, i64>,
    /// Node hosts that have not confirmed an update's rollback: they take no
    /// work ([`crate::updates::holding`]).
    held: BTreeSet<String>,
    requests: HashMap<String, Pending>,
    streams: HashMap<String, Stream>,
    inferences: HashMap<(String, String), Running>,
    /// Reader runs for pages a node read ([`crate::reader`]), by node and
    /// request id.
    readers: HashMap<(String, String), RunningRead>,
    agent_requests: HashMap<String, usize>,
}

#[derive(Default)]
pub struct NodeRegistry {
    state: Mutex<State>,
    next_link: AtomicU64,
    /// Aggregate chunked-snapshot reassembly bytes in use, per node.
    chunk_budgets: Mutex<HashMap<String, Arc<AtomicUsize>>>,
}

/// Constant-time comparison of a node's bearer token with its secret.
pub fn valid_node_token(
    tokens: &indexmap::IndexMap<String, String>,
    node_id: &str,
    token: &str,
) -> bool {
    let Some(expected) = tokens.get(node_id) else {
        return false;
    };
    if token.is_empty() || token.len() > 4096 || token.len() != expected.len() {
        return false;
    }
    bool::from(token.as_bytes().ct_eq(expected.as_bytes()))
}

fn too_many_streams() -> ApiError {
    ApiError::new(503, "node_error", "Too many open terminal streams")
}

/// One message of a node in flight to the coordinator ([`NodeRegistry::relay_slot`]).
pub(crate) struct RelaySlot {
    registry: Arc<NodeRegistry>,
    node_id: String,
}

impl Drop for RelaySlot {
    fn drop(&mut self) {
        self.registry.lock().relaying.remove(&self.node_id);
    }
}

pub fn node_offline() -> ApiError {
    ApiError::new(503, "node_offline", "Node is offline")
}

impl State {
    /// Requests pending on `node_id`.
    fn requests_on(&self, node_id: &str) -> usize {
        self.requests
            .values()
            .filter(|pending| pending.node_id == node_id)
            .count()
    }

    /// Streams open on `node_id`.
    fn streams_on(&self, node_id: &str) -> usize {
        self.streams
            .values()
            .filter(|stream| stream.node_id == node_id)
            .count()
    }
}

impl NodeRegistry {
    fn lock(&self) -> MutexGuard<'_, State> {
        self.state
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    fn link_of(state: &State, node_id: &str) -> ApiResult<Arc<Link>> {
        state
            .connections
            .get(node_id)
            .filter(|connection| connection.link.outbox.is_open())
            .map(|connection| connection.link.clone())
            .ok_or_else(node_offline)
    }

    fn reserve_chunk_bytes(&self, node_id: &str, bytes: usize) -> Option<ChunkBudgetGuard> {
        let used = self
            .chunk_budgets
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .entry(node_id.to_owned())
            .or_insert_with(|| Arc::new(AtomicUsize::new(0)))
            .clone();
        if add_atomic_bounded(&used, bytes, SNAPSHOT_CHUNK_MAX_REASSEMBLY_BYTES) {
            Some(ChunkBudgetGuard { used, bytes })
        } else {
            None
        }
    }

    pub fn get(&self, node_id: &str) -> Option<ConnectedNode> {
        let state = self.lock();
        state
            .connections
            .get(node_id)
            .map(|connection| connection.node.clone())
            .or_else(|| {
                #[cfg(test)]
                {
                    state.test_connections.get(node_id).cloned()
                }
                #[cfg(not(test))]
                {
                    None
                }
            })
    }

    pub fn list(&self) -> Vec<ConnectedNode> {
        let state = self.lock();
        let mut nodes: Vec<_> = state
            .connections
            .values()
            .map(|connection| connection.node.clone())
            .collect();
        #[cfg(test)]
        nodes.extend(state.test_connections.values().cloned());
        nodes.sort_by_key(|node| node.connected_at);
        nodes
    }

    /// The nodes that registered since the Gateway started and are not
    /// connected now, by id, among those `configured` accepts (a node whose
    /// token was removed is not listed).
    pub fn offline_list(&self, configured: impl Fn(&str) -> bool) -> Vec<OfflineNode> {
        let state = self.lock();
        let connected = |id: &str| {
            state.connections.contains_key(id) || {
                #[cfg(test)]
                {
                    state.test_connections.contains_key(id)
                }
                #[cfg(not(test))]
                {
                    false
                }
            }
        };
        let mut nodes: Vec<_> = state
            .seen
            .values()
            .filter(|node| !connected(&node.id) && configured(&node.id))
            .cloned()
            .collect();
        nodes.sort_by(|a, b| a.id.cmp(&b.id));
        nodes
    }

    /// The nodes on update-only links (P69), oldest first.
    pub fn update_only_list(&self) -> Vec<UpdateOnlyNode> {
        let state = self.lock();
        let mut nodes: Vec<_> = state
            .update_only
            .values()
            .map(|connection| connection.node.clone())
            .collect();
        nodes.sort_by_key(|node| node.connected_at);
        nodes
    }

    /// The nodes closed for a node protocol the Gateway cannot serve and
    /// that have not connected since, by id.
    /// Whether another machine tried to connect with `node_id`'s identity
    /// lately. A node that goes on trying is refused every few seconds.
    pub fn duplicate_refused(&self, node_id: &str) -> bool {
        self.lock()
            .duplicates
            .get(node_id)
            .is_some_and(|at| at.elapsed() < DUPLICATE_SHOWN)
    }

    /// The open link of `node_id` when it runs on a machine other than
    /// `machine`. Unknown machines are taken to be the same one.
    fn link_on_another_machine(&self, node_id: &str, machine: Option<&str>) -> Option<Arc<Link>> {
        let state = self.lock();
        let connection = state.connections.get(node_id)?;
        let theirs = connection.node.host.as_ref()?.machine.as_deref()?;
        (connection.link.outbox.is_open() && theirs != machine?).then(|| connection.link.clone())
    }

    pub fn refused_list(&self) -> Vec<RefusedNode> {
        let state = self.lock();
        let mut nodes: Vec<_> = state.refused.values().cloned().collect();
        nodes.sort_by(|a, b| a.id.cmp(&b.id));
        nodes
    }

    /// The allowance for one message of `node_id` in flight to the
    /// coordinator ([`MAX_RELAYS`] nodes at once, one message each): the
    /// whole relay buffer. Dropping the slot frees it.
    pub(crate) fn relay_slot(self: &Arc<Self>, node_id: &str) -> Option<RelaySlot> {
        let mut state = self.lock();
        if state.relaying.len() >= MAX_RELAYS || !state.relaying.insert(node_id.to_owned()) {
            return None;
        }
        Some(RelaySlot {
            registry: self.clone(),
            node_id: node_id.to_owned(),
        })
    }

    pub fn set_held(&self, held: BTreeSet<String>) {
        self.lock().held = held;
    }

    pub fn held(&self) -> BTreeSet<String> {
        self.lock().held.clone()
    }

    /// Refuses new work for a held node. Reading it is harmless.
    fn refuse_held(&self, node_id: &str) -> ApiResult<()> {
        if self.lock().held.contains(node_id) {
            return Err(ApiError::new(
                503,
                "node_offline",
                "This computer has not confirmed that the update was rolled back; it takes no \
                 work until it does",
            )
            .unsent());
        }
        Ok(())
    }

    /// The coordinator answered a message of `node_id`'s participant.
    pub(crate) fn participant_seen(&self, node_id: &str, at_ms: i64) {
        self.lock().participants.insert(node_id.to_owned(), at_ms);
    }

    /// The nodes whose participant the coordinator answered within
    /// [`PARTICIPANT_PRESENT_MS`] of `now_ms`.
    pub fn participants_present(&self, now_ms: i64) -> HashSet<String> {
        self.lock()
            .participants
            .iter()
            .filter(|(_, at)| now_ms.saturating_sub(**at) <= PARTICIPANT_PRESENT_MS)
            .map(|(id, _)| id.clone())
            .collect()
    }

    pub fn count(&self) -> usize {
        let state = self.lock();
        state.connections.len() + {
            #[cfg(test)]
            {
                state.test_connections.len()
            }
            #[cfg(not(test))]
            {
                0
            }
        }
    }

    #[cfg(test)]
    pub(crate) fn set_test_node(
        &self,
        node: ConnectedNode,
        request: impl Fn(NodeHttpRequest) -> ApiResult<NodeHttpResponse> + Send + Sync + 'static,
    ) {
        let mut state = self.lock();
        state.test_connection_ids.insert(
            node.id.clone(),
            NodeConnection(self.next_link.fetch_add(1, Ordering::Relaxed)),
        );
        state.test_connections.insert(node.id.clone(), node);
        state.test_request = Some(Arc::new(request));
    }

    /// A test node no longer announces any workspace.
    #[cfg(test)]
    pub(crate) fn forget_test_workspaces(&self, node_id: &str) {
        if let Some(node) = self.lock().test_connections.get_mut(node_id) {
            node.workspaces.clear();
        }
    }

    /// A test node went offline.
    #[cfg(test)]
    pub(crate) fn drop_test_node(&self, node_id: &str) {
        let mut state = self.lock();
        if let Some(node) = state.test_connections.remove(node_id) {
            state
                .seen
                .insert(node_id.to_owned(), OfflineNode::of(&node));
        }
    }

    /// `raw` is the node's answer the workspace was parsed from, listed
    /// as it is (see [`ConnectedNode::added`]).
    pub fn add_workspace(
        &self,
        node_id: &str,
        workspace: RegisteredWorkspace,
        raw: Value,
    ) -> ApiResult<()> {
        let mut state = self.lock();
        #[cfg(test)]
        if let Some(node) = state.test_connections.get_mut(node_id) {
            if let Some(existing) = node
                .workspaces
                .iter_mut()
                .find(|item| item.id == workspace.id)
            {
                *existing = workspace.clone();
            } else {
                node.workspaces.push(workspace.clone());
            }
            node.added.insert(workspace.id, raw);
            return Ok(());
        }
        let node = &mut state
            .connections
            .get_mut(node_id)
            .ok_or_else(node_offline)?
            .node;
        if !node.workspaces.iter().any(|item| item.id == workspace.id) {
            node.added.insert(workspace.id.clone(), raw);
            node.workspaces.push(workspace);
        }
        Ok(())
    }

    /// A continuation can add a private workspace without reconnecting. Keep
    /// the live registry in step with the node's durable response.
    pub fn upsert_workspace(
        &self,
        node_id: &str,
        workspace: RegisteredWorkspace,
        raw: Value,
    ) -> ApiResult<()> {
        let mut state = self.lock();
        #[cfg(test)]
        if let Some(node) = state.test_connections.get_mut(node_id) {
            if let Some(existing) = node
                .workspaces
                .iter_mut()
                .find(|item| item.id == workspace.id)
            {
                *existing = workspace.clone();
            } else {
                node.workspaces.push(workspace.clone());
            }
            node.added.insert(workspace.id, raw);
            return Ok(());
        }
        let node = &mut state
            .connections
            .get_mut(node_id)
            .ok_or_else(node_offline)?
            .node;
        if let Some(existing) = node
            .workspaces
            .iter_mut()
            .find(|item| item.id == workspace.id)
        {
            *existing = workspace.clone();
        } else {
            node.workspaces.push(workspace.clone());
        }
        node.added.insert(workspace.id, raw);
        Ok(())
    }

    /// Capture the connection whose capabilities are about to be checked.
    pub(crate) fn connection(&self, node_id: &str) -> ApiResult<NodeConnection> {
        let state = self.lock();
        #[cfg(test)]
        if let Some(id) = state.test_connection_ids.get(node_id) {
            return Ok(*id);
        }
        Ok(NodeConnection(Self::link_of(&state, node_id)?.id))
    }

    /// Reject a completed probe whose connection has already been replaced,
    /// before reserving a command. The send itself checks atomically again.
    pub(crate) fn require_connection(
        &self,
        node_id: &str,
        expected: NodeConnection,
    ) -> ApiResult<()> {
        if self.connection(node_id)? != expected {
            return Err(connection_changed());
        }
        Ok(())
    }

    /// Send only to the connection that supplied the checked capabilities.
    pub(crate) async fn request_on(
        &self,
        node_id: &str,
        connection: NodeConnection,
        data: NodeHttpRequest,
    ) -> ApiResult<NodeHttpResponse> {
        self.request_scoped(node_id, Some(connection), data, false)
            .await
    }

    /// Replay an HTTP request on the node. `Ok` with the node's status and
    /// body (4xx/5xx included); `Err` only when the transport fails, in
    /// which case the outcome on the node is unknown.
    pub async fn request(
        &self,
        node_id: &str,
        data: NodeHttpRequest,
    ) -> ApiResult<NodeHttpResponse> {
        self.request_scoped(node_id, None, data, false).await
    }

    /// Replay the Gateway's opted-in session snapshot GET, which alone may
    /// answer in bounded [`SnapshotChunkPart`]s on the same request id.
    pub(crate) async fn request_chunked(
        &self,
        node_id: &str,
        data: NodeHttpRequest,
    ) -> ApiResult<NodeHttpResponse> {
        self.request_scoped(node_id, None, data, true).await
    }

    async fn request_scoped(
        &self,
        node_id: &str,
        connection: Option<NodeConnection>,
        data: NodeHttpRequest,
        chunked: bool,
    ) -> ApiResult<NodeHttpResponse> {
        if data.method != HttpMethod::Get {
            self.refuse_held(node_id)?;
        }
        #[cfg(test)]
        {
            let test_request = {
                let state = self.lock();
                if connection.is_some_and(|id| {
                    state
                        .test_connection_ids
                        .get(node_id)
                        .is_some_and(|current| id != *current)
                }) {
                    return Err(connection_changed());
                }
                state
                    .test_connections
                    .contains_key(node_id)
                    .then(|| state.test_request.clone())
                    .flatten()
            };
            if let Some(test_request) = test_request {
                return test_request(data);
            }
        }
        // The Node can spend 30 seconds draining execution fences before
        // it replies. Allow transport time without extending other requests.
        let timeout = if data.url.ends_with("/drain") && data.url.contains("/execution-fences/") {
            Duration::from_secs(40)
        } else {
            REQUEST_TIMEOUT
        };
        self.correlated_request(
            node_id,
            "request",
            serde_json::to_value(data).map_err(|_| ApiError::internal())?,
            connection,
            chunked,
            timeout,
        )
        .await
    }

    async fn correlated_request(
        &self,
        node_id: &str,
        kind: &str,
        data: Value,
        connection: Option<NodeConnection>,
        chunked: bool,
        timeout: Duration,
    ) -> ApiResult<NodeHttpResponse> {
        let request_id = uuid();
        let (reply, answer) = oneshot::channel();
        // Serialized before the lock: a request may carry an upload.
        let mut frame = json!({ "type": kind, "requestId": request_id, "data": data });
        // Beside `data`, for the Node's lines about a client's request.
        if kind == "request"
            && let Some(client) = crate::log::current_request()
        {
            frame["clientRequest"] = json!(&*client);
        }
        let text = frame.to_string();
        drop(frame);
        {
            let mut state = self.lock();
            // Every early return below happens before the frame is queued on the
            // link and before the request is registered as pending: no copy of
            // it can reach the Node, so each is marked `unsent`. Everything
            // after the registration (timeout, link loss) leaves it unmarked.
            if state.requests_on(node_id) >= MAX_PENDING_REQUESTS {
                return Err(
                    ApiError::new(503, "node_error", "Too many pending node requests").unsent(),
                );
            }
            let link = Self::link_of(&state, node_id).map_err(ApiError::unsent)?;
            if connection.is_some_and(|expected| expected.0 != link.id) {
                return Err(connection_changed());
            }
            if let Err(failure) = link.send_text(text, 0) {
                return Err(match failure {
                    SendFailure::TooLarge => ApiError::new(
                        413,
                        "payload_too_large",
                        "Request is too large to relay to the node",
                    ),
                    SendFailure::Backpressure => {
                        ApiError::new(503, "node_error", "Node link is congested; try again")
                    }
                    SendFailure::Failed => {
                        ApiError::new(503, "node_offline", "Node connection failed")
                    }
                }
                .unsent());
            }
            let link_id = link.id;
            state.requests.insert(
                request_id.clone(),
                Pending {
                    node_id: node_id.to_owned(),
                    link_id,
                    reply,
                    chunks: chunked.then_some(ChunkTarget::Empty),
                    heard: tokio::time::Instant::now(),
                },
            );
        }
        /// Forgets the request however this future ends (dropped included).
        struct Forget<'a>(&'a NodeRegistry, &'a str);
        impl Drop for Forget<'_> {
            fn drop(&mut self) {
                self.0.lock().requests.remove(self.1);
            }
        }
        let _forget = Forget(self, &request_id);
        // A large answer comes in parts over a slow link: the limit is on the
        // time without one, not on the whole of it.
        let mut answer = answer;
        let mut deadline = tokio::time::Instant::now() + timeout;
        let outcome = loop {
            match tokio::time::timeout_at(deadline, &mut answer).await {
                Ok(outcome) => break Ok(outcome),
                Err(elapsed) => {
                    let heard = self.lock().requests.get(&request_id).map(|p| p.heard);
                    match heard.map(|heard| heard + timeout) {
                        Some(later) if later > deadline => deadline = later,
                        _ => break Err(elapsed),
                    }
                }
            }
        };
        match outcome {
            Ok(Ok(result)) => result,
            Ok(Err(_)) => Err(ApiError::new(
                503,
                "node_offline",
                "Node disconnected; outcome may be unknown",
            )),
            Err(_) => Err(ApiError::new(
                504,
                "node_timeout",
                "Node response timed out; outcome may be unknown",
            )),
        }
    }

    /// Relay a browser terminal (or browser view) WebSocket to the node.
    pub fn open_stream(
        self: &Arc<Self>,
        node_id: &str,
        target: Value,
        browser: bool,
        handlers: Arc<dyn StreamHandlers>,
    ) -> ApiResult<RelayedStream> {
        self.refuse_held(node_id)?;
        let stream_id = uuid();
        let link = {
            let mut state = self.lock();
            let link = Self::link_of(&state, node_id)?;
            if state.streams_on(node_id) >= MAX_TERMINAL_STREAMS {
                return Err(too_many_streams());
            }
            state.streams.insert(
                stream_id.clone(),
                Stream {
                    node_id: node_id.to_owned(),
                    link: link.clone(),
                    handlers,
                },
            );
            link
        };
        let mut frame = json!({ "type": "terminal_open", "streamId": stream_id });
        if let (Some(frame), Value::Object(target)) = (frame.as_object_mut(), target) {
            frame.extend(target);
        }
        if let Err(failure) = link.send(&frame, 0) {
            self.fail_stream(&stream_id, failure);
        }
        Ok(RelayedStream {
            registry: Arc::downgrade(self),
            stream_id,
            link,
            max_bytes: if browser {
                BROWSER_MESSAGE_MAX_BYTES
            } else {
                TERMINAL_MESSAGE_MAX_BYTES
            },
        })
    }

    fn fail_stream(&self, stream_id: &str, failure: SendFailure) {
        let (code, reason) = if failure == SendFailure::Failed {
            (1011, "node connection failed")
        } else {
            (1013, "node link congested")
        };
        self.end_stream(stream_id, true, Some((code, reason)));
    }

    /// One finalizer for local detach, remote close and link loss. Never kills the shell.
    fn end_stream(&self, stream_id: &str, detach: bool, close: Option<(u16, &str)>) {
        let Some(stream) = self.lock().streams.remove(stream_id) else {
            return;
        };
        if detach && stream.link.outbox.is_open() {
            let frame = json!({ "type": "terminal_close", "streamId": stream_id });
            if stream
                .link
                .send(&frame, STREAM_CLOSE_RESERVE_BYTES)
                .is_err()
            {
                // Close this original link: its teardown detaches every
                // subscription. Never send an old stream's close on a new link.
                stream.link.close(1013, "stream cleanup failed");
            }
        }
        if let Some((code, reason)) = close {
            stream.handlers.on_close(code, reason);
        }
    }

    /// The node is gone: its requests, streams and inferences fail. Running
    /// inference and reader tasks are stopped, not aborted, so their charges
    /// settle and reported usage is recorded.
    fn fail_node(&self, node_id: &str) {
        let streams = {
            let mut state = self.lock();
            let mut stops: Vec<_> = state
                .inferences
                .extract_if(|_, running| running.node_id == node_id)
                .map(|(_, running)| running.stop)
                .collect();
            stops.extend(
                state
                    .readers
                    .extract_if(|_, running| running.node_id == node_id)
                    .map(|(_, running)| running.stop),
            );
            for stop in stops {
                stop.send_replace(true);
            }
            let requests: Vec<_> = state
                .requests
                .extract_if(|_, pending| pending.node_id == node_id)
                .map(|(_, pending)| pending.reply)
                .collect();
            for reply in requests {
                let _ = reply.send(Err(ApiError::new(
                    503,
                    "node_offline",
                    "Node disconnected; outcome may be unknown",
                )));
            }
            state
                .streams
                .iter()
                .filter(|(_, stream)| stream.node_id == node_id)
                .map(|(id, _)| id.clone())
                .collect::<Vec<String>>()
        };
        for stream_id in streams {
            self.end_stream(&stream_id, false, Some((1012, "node disconnected")));
        }
    }

    /// Push the current providers to every node.
    pub fn broadcast(&self, frame: &Value) {
        let links: Vec<_> = self
            .lock()
            .connections
            .values()
            .map(|connection| connection.link.clone())
            .collect();
        for link in links {
            if link.outbox.is_open() {
                let _ = link.send(frame, 0);
            }
        }
    }

    pub fn close_all(&self) {
        let node_ids: Vec<String> = self.lock().connections.keys().cloned().collect();
        for node_id in &node_ids {
            self.fail_node(node_id);
        }
        let links: Vec<_> = self
            .lock()
            .connections
            .drain()
            .map(|(_, connection)| connection.link)
            .collect();
        for link in links {
            link.close(1001, "daemon shutting down");
        }
    }

    fn cancel_inference(&self, node_id: &str, request_id: &str) {
        let mut state = self.lock();
        let running = state
            .inferences
            .remove(&(node_id.to_owned(), request_id.to_owned()));
        if let Some(running) = &running {
            running.stop.send_replace(true);
        }
    }

    /// Queue a serialized delta only while `stop`'s run is still current and
    /// uncancelled. Returns `None` for a stale run, `Some(sent)` otherwise.
    fn send_inference_delta(
        &self,
        key: &(String, String),
        stop: &tokio::sync::watch::Sender<bool>,
        link: &Link,
        text: String,
    ) -> Option<bool> {
        let state = self.lock();
        let current = state
            .inferences
            .get(key)
            .is_some_and(|running| running.stop.same_channel(stop) && !*stop.borrow());
        if !current {
            return None;
        }
        let sent = enqueue_inference(link, text);
        drop(state);
        Some(sent)
    }

    /// Remove the inference `key` only when it is still `stop`'s run, and
    /// queue its end event before releasing the registry lock. An old task
    /// can therefore never remove or answer a same-key replacement.
    fn finish_inference(
        &self,
        key: &(String, String),
        stop: &tokio::sync::watch::Sender<bool>,
        link: &Link,
        event: Value,
    ) {
        let primary = inference_text(&key.1, event);
        let fallback = inference_text(&key.1, model_error("limit_exceeded"));
        let sent = {
            let mut state = self.lock();
            if !state
                .inferences
                .get(key)
                .is_some_and(|running| running.stop.same_channel(stop))
            {
                return;
            }
            let sent = enqueue_inference(link, primary) || enqueue_inference(link, fallback);
            state.inferences.remove(key);
            sent
        };
        if !sent {
            link.close(1013, "inference buffer limit");
        }
    }

    /// The node's [`NodeMessage::ReaderCancel`]: an unclaimed read stops and
    /// sends no answer; a claimed read comes too late to cancel. Its task is
    /// not aborted, so that it settles its charge. An unknown read is ignored.
    fn cancel_reader(&self, node_id: &str, request_id: &str) {
        let mut state = self.lock();
        let key = (node_id.to_owned(), request_id.to_owned());
        let stop = match state.readers.get(&key) {
            Some(running) if !running.claimed => Some(running.stop.clone()),
            _ => None,
        };
        if let Some(stop) = stop {
            stop.send_replace(true);
            state.readers.remove(&key);
        }
    }

    /// Claim the reader `key` for `stop`'s run. The entry stays marked until
    /// its answer is queued, so a same-key replacement cannot start while
    /// the digest is being recorded.
    fn claim_reader(
        &self,
        key: &(String, String),
        stop: &tokio::sync::watch::Sender<bool>,
    ) -> bool {
        let mut state = self.lock();
        let Some(running) = state.readers.get_mut(key) else {
            return false;
        };
        if running.claimed || !running.stop.same_channel(stop) {
            return false;
        }
        running.claimed = true;
        true
    }

    /// Remove the reader `key` only when it is still `stop`'s run with the
    /// expected claim state, and queue its answer before releasing the
    /// registry lock. An old task can never remove or answer a replacement.
    fn finish_reader(
        &self,
        key: &(String, String),
        stop: &tokio::sync::watch::Sender<bool>,
        claimed: bool,
        link: &Link,
        result: Result<pirc_protocol::ReaderDigest, pirc_protocol::ReaderError>,
    ) {
        let primary = reader_end_text(&key.1, result);
        let fallback = reader_end_text(&key.1, Err(reader_too_large()));
        let close = {
            let mut state = self.lock();
            let ours = state.readers.get(key).is_some_and(|running| {
                running.stop.same_channel(stop) && running.claimed == claimed
            });
            if !ours {
                return;
            }
            let mut sent = match primary {
                Some(text) => enqueue_reader_end(link, text),
                None => Err(SendFailure::Failed),
            };
            if sent == Err(SendFailure::TooLarge) {
                sent = match fallback {
                    Some(text) => enqueue_reader_end(link, text),
                    None => Err(SendFailure::Failed),
                };
            }
            state.readers.remove(key);
            sent.is_err()
        };
        if close {
            link.close(1013, "inference buffer limit");
        }
    }

    /// Release the chat node: the link closes and its sessions go offline.
    pub fn disconnect(&self, app: &App, node_id: &str, reason: &str) {
        let Some(connection) = self.lock().connections.remove(node_id) else {
            return;
        };
        self.fail_node(node_id);
        app.on_node_disconnect(node_id);
        connection.link.close(4000, reason);
    }
}

/// The gateway's handle on a relayed stream.
pub struct RelayedStream {
    registry: std::sync::Weak<NodeRegistry>,
    stream_id: String,
    link: Arc<Link>,
    max_bytes: usize,
}

impl RelayedStream {
    /// Forward one browser message (already parsed JSON).
    pub fn send(&self, message: &Value) {
        let Some(registry) = self.registry.upgrade() else {
            return;
        };
        if !registry.lock().streams.contains_key(&self.stream_id) {
            return;
        }
        if message.to_string().len() > self.max_bytes {
            registry.end_stream(&self.stream_id, true, Some((1009, "message too large")));
            return;
        }
        let frame =
            json!({ "type": "terminal_input", "streamId": self.stream_id, "message": message });
        if let Err(failure) = self.link.send(&frame, 0) {
            registry.fail_stream(&self.stream_id, failure);
        }
    }

    /// Detach (the browser left).
    pub fn close(&self) {
        if let Some(registry) = self.registry.upgrade() {
            registry.end_stream(&self.stream_id, true, None);
        }
    }
}

// ---- the link -------------------------------------------------------------

/// Serve one `/node/connect` socket of `node_id` (credentials already checked).
pub async fn serve(app: AppState, node_id: String, socket: WebSocket) {
    let (outbox, mut stream) = Outbox::start(socket);
    let admitted = {
        let mut state = app.nodes.lock();
        let admitted = state.pending_registrations < MAX_PENDING_REGISTRATIONS;
        if admitted {
            state.pending_registrations += 1;
        }
        admitted
    };
    if !admitted {
        outbox.close(1013, "too many pending registrations");
        receive(&outbox, &mut stream, |_| {}).await;
        return;
    }
    let link = Arc::new(Link {
        id: app.nodes.next_link.fetch_add(1, Ordering::Relaxed),
        outbox: outbox.clone(),
    });
    // 10 s to register, then at most 45 s between heartbeats.
    let seen = Arc::new(Mutex::new((Instant::now(), false)));
    let watchdog = {
        let outbox = outbox.clone();
        let seen = seen.clone();
        tokio::spawn(async move {
            let mut interval = tokio::time::interval(Duration::from_secs(5));
            loop {
                interval.tick().await;
                let (last, registered) = *seen.lock().unwrap_or_else(|p| p.into_inner());
                let limit = Duration::from_secs(if registered { 45 } else { 10 });
                if last.elapsed() > limit {
                    outbox.close(4001, "heartbeat timeout");
                    return;
                }
            }
        })
    };
    let mut session = LinkSession {
        app: app.clone(),
        node_id,
        link,
        registered: false,
        update_only: None,
        ignored: false,
        seen,
    };
    receive(&outbox, &mut stream, |received| session.handle(received)).await;
    watchdog.abort();
    session.closed();
}

struct LinkSession {
    app: AppState,
    node_id: String,
    link: Arc<Link>,
    registered: bool,
    /// The envelope version of an update-only link (P69): the node protocols
    /// differ, and nothing but updater messages and heartbeats is carried.
    update_only: Option<u64>,
    /// A frame an update-only link ignored was logged.
    ignored: bool,
    seen: Arc<Mutex<(Instant, bool)>>,
}

/// Limits the TS schemas put on node frames (`protocol-schema.ts`).
fn within_limits(message: &NodeMessage) -> bool {
    let chars = |text: &str| text.chars().count();
    match message {
        NodeMessage::Register(_) => false,
        NodeMessage::ModelStart {
            request_id,
            request,
            session,
        } => {
            (1..=100).contains(&chars(request_id))
                && (1..=200).contains(&chars(session))
                && valid_inference_request(request)
        }
        NodeMessage::ModelCancel { request_id } | NodeMessage::ReaderCancel { request_id } => {
            (1..=100).contains(&chars(request_id))
        }
        NodeMessage::Activity { sessions } => {
            sessions.len() <= 10_000 && sessions.iter().all(|item| chars(&item.id) <= 200)
        }
        NodeMessage::MemoryMirror {
            ledger_key, lines, ..
        } => {
            ledger_key.len() == 16
                && ledger_key
                    .bytes()
                    .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
                && lines.len() <= 10_000
        }
        NodeMessage::AgentRequest {
            request_id,
            session_id,
            op,
            ..
        } => {
            (1..=100).contains(&chars(request_id))
                && (1..=200).contains(&chars(session_id))
                && chars(op) <= 1000
        }
        NodeMessage::ReaderStart {
            request_id,
            session,
            url,
            final_url,
            title,
            text,
            links,
            question,
        } => {
            use pirc_protocol::reader::{
                READER_LINK_MAX_CHARS, READER_PAGE_LINKS_MAX, READER_TEXT_MAX_CHARS,
                valid_web_read_question,
            };
            (1..=100).contains(&chars(request_id))
                && (1..=200).contains(&chars(session))
                && (1..=READER_LINK_MAX_CHARS).contains(&chars(url))
                && (1..=READER_LINK_MAX_CHARS).contains(&chars(final_url))
                && chars(title) <= crate::reader::READER_TITLE_MAX_CHARS
                && chars(text) <= READER_TEXT_MAX_CHARS + crate::reader::READER_TEXT_NOTE_MAX_CHARS
                && links.len() <= READER_PAGE_LINKS_MAX
                && links
                    .iter()
                    .all(|link| chars(link) <= READER_LINK_MAX_CHARS)
                && question.as_deref().is_none_or(valid_web_read_question)
        }
        _ => true,
    }
}

fn valid_inference_request(request: &InferenceRequest) -> bool {
    let chars = |text: &str| text.chars().count();
    (1..=200).contains(&chars(&request.provider_name))
        && (1..=500).contains(&chars(&request.model_id))
        && request.messages.len() <= 20_000
        && request.tools.len() <= 1000
        && request
            .tools
            .iter()
            .all(|tool| (1..=200).contains(&chars(&tool.name)))
        && (1..=500).contains(&chars(&request.session_id))
        && request
            .max_tokens
            .is_none_or(|max| (1..=1_000_000).contains(&max))
}

/// A memory ledger key as nodes compute it: 16 lowercase hex digits.
pub fn valid_ledger_key(key: &str) -> bool {
    key.len() == 16
        && key
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}

/// Drop a ledger key the Gateway would not accept; the workspace is still
/// registered, and its sessions' mirror questions are refused.
pub fn sanitize_ledger_key(workspace: &mut RegisteredWorkspace) {
    if workspace
        .ledger_key
        .as_deref()
        .is_some_and(|key| !valid_ledger_key(key))
    {
        workspace.ledger_key = None;
    }
}

/// A workspace ID and the names of roles (`protocol-schema.ts`).
/// Drop a repository key that is not one a node could have made
/// ([`pirc_protocol::valid_repo`]).
pub fn sanitize_repo(workspace: &mut RegisteredWorkspace) {
    if workspace
        .repo
        .as_deref()
        .is_some_and(|repo| !pirc_protocol::valid_repo(repo))
    {
        workspace.repo = None;
    }
}

/// A host report the Gateway can show. One it cannot is dropped, so the
/// node is listed as "version unknown" instead of being refused.
fn valid_host(host: &pirc_protocol::HostReport) -> bool {
    let short = |text: &str, max: usize| {
        (1..=max).contains(&text.len()) && text.bytes().all(|b| b.is_ascii_graphic())
    };
    short(&host.version, 64)
        && short(&host.platform, 64)
        && short(&host.install_kind, 32)
        && host.schema >= 0
}

/// A Chromium report the Gateway can show: versions are four numbers (a
/// node that is not sure says none), as `pirc-release.json` writes them.
/// One that is not valid is dropped alone, so the node still shows its
/// version.
fn valid_chromium(chromium: &pirc_protocol::ChromiumReport) -> bool {
    let version = |text: &str| {
        text.len() <= 32
            && text.split('.').count() == 4
            && text.split('.').all(|part| {
                (1..=9).contains(&part.len()) && part.bytes().all(|b| b.is_ascii_digit())
            })
    };
    version(&chromium.minimum) && chromium.version.as_deref().is_none_or(version)
}

impl ConnectedNode {
    /// Take the Chromium status of a host report a node sent after it
    /// registered (P53), checked as the registration's is. Only the Chromium
    /// part follows: what the binary is does not change while it runs. A
    /// report that is not valid, or has no valid Chromium part, changes
    /// nothing. True when the stored status changed.
    fn follow_chromium(&mut self, host: pirc_protocol::HostReport) -> bool {
        let Some(chromium) = sanitized_host(host).and_then(|host| host.chromium) else {
            return false;
        };
        let Some(known) = self.host.as_mut() else {
            return false;
        };
        if known.chromium.as_ref() == Some(&chromium) {
            return false;
        }
        known.chromium = Some(chromium);
        true
    }
}

/// A machine hash the Gateway keeps (P77): 64 lowercase hex digits, as a
/// SHA-256 is written. Anything else is dropped alone.
fn valid_machine(machine: &str) -> bool {
    machine.len() == 64
        && machine
            .bytes()
            .all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

/// The report as registered: its Chromium and machine parts kept only when
/// valid.
fn sanitized_host(mut host: pirc_protocol::HostReport) -> Option<pirc_protocol::HostReport> {
    if !valid_host(&host) {
        return None;
    }
    host.chromium = host.chromium.filter(valid_chromium);
    host.machine = host.machine.filter(|machine| valid_machine(machine));
    Some(host)
}

const MAX_WORKSPACES: usize = 200;
const MAX_ROLES: usize = 100;

fn valid_registration(registration: &Registration) -> bool {
    let chars = |text: &str| text.chars().count();
    let role_name = |name: &str| {
        let mut bytes = name.bytes();
        bytes.next().is_some_and(|b| b.is_ascii_lowercase())
            && name.len() <= 40
            && bytes.all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_' || b == b'-')
    };
    let mut ids = std::collections::HashSet::new();
    registration.workspaces.iter().all(|workspace| {
        ids.insert(workspace.id.as_str())
            && pirc_config::valid_node_id(&workspace.id)
            && (1..=200).contains(&chars(&workspace.display_name))
            && workspace.roles.as_ref().is_none_or(|roles| {
                roles.iter().all(|role| {
                    role_name(&role.name)
                        && role.description.as_ref().is_none_or(|d| chars(d) <= 500)
                        && role.models.as_ref().is_none_or(|models| {
                            models.len() <= 20 && models.iter().all(|m| chars(m) <= 200)
                        })
                        && role.thinking.as_ref().is_none_or(|t| chars(t) <= 20)
                        && role.tools.as_ref().is_none_or(|tools| {
                            tools.len() <= 64 && tools.iter().all(|t| chars(t) <= 64)
                        })
                        && role.source.as_ref().is_none_or(|s| s == "workspace")
                        && role
                            .overrides
                            .as_ref()
                            .is_none_or(|o| o == "node" || o == "builtin")
                })
            })
    })
}

enum RegistrationLimit {
    Workspaces {
        count: usize,
    },
    Roles {
        id: String,
        display_name: String,
        count: usize,
    },
}

fn registration_limit(registration: &Registration) -> Option<RegistrationLimit> {
    if registration.workspaces.len() > MAX_WORKSPACES {
        return Some(RegistrationLimit::Workspaces {
            count: registration.workspaces.len(),
        });
    }
    registration.workspaces.iter().find_map(|workspace| {
        workspace
            .roles
            .as_ref()
            .filter(|roles| roles.len() > MAX_ROLES)
            .map(|roles| RegistrationLimit::Roles {
                id: workspace.id.clone(),
                display_name: workspace.display_name.clone(),
                count: roles.len(),
            })
    })
}

impl LinkSession {
    fn touch(&self, registered: bool) {
        *self.seen.lock().unwrap_or_else(|p| p.into_inner()) = (Instant::now(), registered);
    }

    fn close(&self, code: u16, reason: &str) {
        self.link.close(code, reason);
    }

    fn send(&self, frame: Value) {
        let _ = self.link.send(&frame, 0);
    }

    fn handle(&mut self, received: Received) {
        if !self.link.outbox.is_open() {
            return;
        }
        let text = match received {
            Received::TooLarge => return self.close(1009, "message too large"),
            Received::Text(text) => text,
            Received::Binary(bytes) => String::from_utf8_lossy(&bytes).into_owned(),
        };
        if text.len() > NODE_FRAME_MAX_BYTES {
            return self.close(1009, "message too large");
        }
        // An update-only link carries envelope messages and heartbeats:
        // anything larger than an envelope is refused before it is parsed.
        if self.update_only.is_some() && text.len() > pirc_protocol::updater::ENVELOPE_MAX_BYTES {
            return self.refuse_updater(None, pirc_protocol::updater::RefusalCode::TooLarge);
        }
        let Ok(message) = serde_json::from_str::<Value>(&text) else {
            return self.close(1007, "invalid JSON");
        };
        if !self.registered {
            return self.register(message);
        }
        // Not only heartbeats: a large answer on a slow link holds them up.
        self.touch(true);
        if self.update_only.is_some() {
            return self.handle_update_only(message);
        }
        let current = self
            .app
            .nodes
            .lock()
            .connections
            .get(&self.node_id)
            .is_some_and(|connection| connection.link.id == self.link.id);
        if !current {
            return self.close(4000, "replaced by new connection");
        }
        match serde_json::from_value::<NodeMessage>(message) {
            Ok(message) if within_limits(&message) => self.dispatch(message),
            _ => self.close(1008, "unsupported message"),
        }
    }

    /// Close a node that speaks another node protocol, and say so in the log
    /// (once a minute for each node: a node retries every few seconds).
    fn refuse_protocol(&self, mismatch: &str, announced: Option<&UpdaterSupport>) {
        let hint = match announced {
            Some(support) => format!(
                "it announces updater envelope versions {:?}, none of which this gateway accepts, so no update-only link",
                support.envelope
            ),
            None => "it announces no updater envelope, so no update-only link".to_owned(),
        };
        crate::log::warn_event(
            "node_refused",
            format!(
                "refused node {:?}: {mismatch}; closed with {PROTOCOL_MISMATCH_CLOSE}; {hint}. \
                 Update this node by hand together with the gateway (docs/deploy/upgrades.md)",
                self.node_id
            ),
        )
        .id("node", &self.node_id)
        .field("code", "node_protocol_mismatch")
        .emit_limited(
            "node protocol",
            &self.node_id,
            crate::sockets::REFUSED_NODE_LOG_INTERVAL,
        );
        self.close(PROTOCOL_MISMATCH_CLOSE, mismatch);
    }

    /// Refuse a registration that exceeds the workspace or role limits: the
    /// node gets the actionable reason before the close and the refusal is
    /// logged once per node, like a protocol refusal.
    fn refuse_registration_limit(&self, limit: RegistrationLimit) {
        let (code, message, close_reason) = match limit {
            RegistrationLimit::Workspaces { count } => (
                "workspace_limit",
                format!(
                    "Node has {count} workspaces; the limit is {MAX_WORKSPACES} workspaces per node; \
                     stop the node and archive {} workspace(s) with `pirc-node archive --archive \
                     <workspace-id> --apply` before reconnecting.",
                    count.saturating_sub(MAX_WORKSPACES)
                ),
                format!(
                    "workspace limit exceeded: {count} > {MAX_WORKSPACES}; archive extra workspaces with `pirc-node archive`"
                ),
            ),
            RegistrationLimit::Roles {
                id,
                display_name,
                count,
            } => (
                "role_limit",
                format!(
                    "Workspace {display_name:?} ({id}) has {count} roles; the limit is {MAX_ROLES} \
                     roles per workspace; remove role files from its .pirc/roles directory or \
                     the node's roles directory so at most {MAX_ROLES} remain."
                ),
                format!(
                    "role limit exceeded: {count} > {MAX_ROLES}; remove role files before reconnecting"
                ),
            ),
        };
        crate::log::warn_limited(
            "node registration limit",
            &self.node_id,
            crate::sockets::REFUSED_NODE_LOG_INTERVAL,
            &format!("refused node {:?}: {message}", self.node_id),
        );
        self.send(json!({
            "type": "registration_error",
            "status": 409,
            "code": code,
            "message": message,
        }));
        self.close(1008, &close_reason);
    }

    /// The node protocols differ and the node speaks an envelope version the
    /// gateway accepts (P69): keep the link open for updater messages alone.
    /// The node is authenticated as on any link; it is not registered, so
    /// nothing is dispatched to it and nothing it sends but updater messages
    /// and heartbeats is read.
    fn open_update_only(
        &mut self,
        message: &Value,
        protocol: Option<i64>,
        updater: UpdaterSupport,
        version: u64,
    ) {
        let host = message
            .get("host")
            .and_then(|host| serde_json::from_value(host.clone()).ok())
            .and_then(sanitized_host);
        let role = message
            .get("role")
            .and_then(|role| serde_json::from_value(role.clone()).ok());
        self.registered = true;
        self.update_only = Some(version);
        let registry = &self.app.nodes;
        {
            let mut state = registry.lock();
            state.pending_registrations = state.pending_registrations.saturating_sub(1);
        }
        self.replace_previous_links();
        self.touch(true);
        let stamp = now_ms();
        let previous = {
            let mut state = registry.lock();
            state.refused.remove(&self.node_id);
            state.update_only.insert(
                self.node_id.clone(),
                UpdateOnlyConnection {
                    link: self.link.clone(),
                    node: UpdateOnlyNode {
                        id: self.node_id.clone(),
                        role,
                        host,
                        protocol,
                        updater,
                        connected_at: stamp,
                        last_seen_at: stamp,
                    },
                },
            )
        };
        if let Some(previous) = previous {
            previous.link.close(4000, "replaced by new connection");
        }
        self.send(json!({
            "type": "update_only",
            "envelope": version,
            "nodeProtocol": NODE_PROTOCOL_VERSION,
        }));
        crate::log::warn_event(
            "node_link_update_only",
            format!(
                "node {:?} speaks node protocol {} and this gateway {NODE_PROTOCOL_VERSION}: its \
                 link is update-only (updater envelope {version}); no work is dispatched to it \
                 until it runs the same node protocol",
                self.node_id,
                protocol.map_or_else(|| "1".to_owned(), |protocol| protocol.to_string()),
            ),
        )
        .id("node", &self.node_id)
        .emit_limited(
            "update-only link",
            &self.node_id,
            crate::sockets::REFUSED_NODE_LOG_INTERVAL,
        );
        self.app.updates_changed();
    }

    /// The first machine keeps the identity; the second is told why. The
    /// first link is asked to answer, so that one that is in fact gone (the
    /// old machine switched off) is dropped and the second gets in on its
    /// next attempt.
    fn refuse_duplicate(&self, first: Arc<Link>) {
        let shown = self.app.nodes.duplicate_refused(&self.node_id);
        self.app
            .nodes
            .lock()
            .duplicates
            .insert(self.node_id.clone(), Instant::now());
        let message = "Another machine is connected with this node identity. Stop pirc on the \
                       old machine, or pair this one as a new node.";
        self.send(json!({
            "type": "registration_error",
            "status": 409,
            "code": "node_identity_in_use",
            "message": message,
        }));
        self.close(4409, "node_identity_in_use");
        crate::log::warn_event(
            "node_identity_in_use",
            "a second machine tried to connect with a connected node's identity and was refused",
        )
        .id("node", &self.node_id)
        .emit_limited(
            "duplicate node",
            &self.node_id,
            crate::sockets::REFUSED_NODE_LOG_INTERVAL,
        );
        if !shown {
            self.app.directory_changed();
        }
        let heard = first.outbox.heard();
        first.outbox.ping();
        let app = self.app.clone();
        let node_id = self.node_id.clone();
        tokio::spawn(async move {
            tokio::time::sleep(PROBE_WAIT).await;
            let current = app
                .nodes
                .lock()
                .connections
                .get(&node_id)
                .is_some_and(|connection| connection.link.id == first.id);
            if current && first.outbox.heard() == heard {
                app.nodes.lock().duplicates.remove(&node_id);
                app.nodes.disconnect(&app, &node_id, "no answer");
                app.directory_changed();
                return;
            }
            // The apps drop the notice once the second machine stops trying.
            tokio::time::sleep(DUPLICATE_SHOWN).await;
            if !app.nodes.duplicate_refused(&node_id)
                && app.nodes.lock().duplicates.remove(&node_id).is_some()
            {
                app.directory_changed();
            }
        });
    }

    /// A node that registers replaces its earlier links: the ordinary one,
    /// with the disconnect events its clients see, and an update-only one.
    fn replace_previous_links(&self) -> bool {
        let registry = &self.app.nodes;
        let previous = registry
            .lock()
            .connections
            .get(&self.node_id)
            .map(|c| c.link.clone());
        let replaced = previous.is_some();
        if let Some(previous) = previous {
            self.app.on_node_disconnect(&self.node_id);
            previous.close(4000, "replaced by new connection");
            // The TS gateway's `ws` emitted the old socket's close at once,
            // while it was still the registered one: a second disconnect.
            // Reproduced, since clients see its events.
            registry.lock().connections.remove(&self.node_id);
            registry.fail_node(&self.node_id);
            self.app.on_node_disconnect(&self.node_id);
            registry.fail_node(&self.node_id);
        }
        let update_only = registry.lock().update_only.remove(&self.node_id);
        if let Some(previous) = update_only {
            previous.link.close(4000, "replaced by new connection");
        }
        replaced
    }

    /// The line of a registered link: restored after a loss (with how long
    /// the node was away), in place of one still open, or the first.
    fn report_link(&self, replaced: bool) {
        let away = self
            .app
            .nodes
            .lock()
            .lost
            .remove(&self.node_id)
            .map(|lost| lost.elapsed());
        let line = match away {
            Some(away) => crate::log::info_event("node_link_restored", "a node link was restored")
                .duration(away),
            None if replaced => crate::log::warn_event(
                "node_link_replaced",
                "a node opened a new link while its earlier one was still open",
            ),
            None => crate::log::info_event("node_link_connected", "a node connected"),
        };
        line.id("node", &self.node_id).emit();
    }

    /// Keep what a refused node said about itself, to name it on the updates
    /// page as needing an update by hand.
    fn remember_refused(
        &self,
        message: &Value,
        protocol: Option<i64>,
        updater: Option<UpdaterSupport>,
    ) {
        let node = RefusedNode {
            id: self.node_id.clone(),
            role: message
                .get("role")
                .and_then(|role| serde_json::from_value(role.clone()).ok()),
            host: message
                .get("host")
                .and_then(|host| serde_json::from_value(host.clone()).ok())
                .and_then(sanitized_host),
            protocol,
            updater,
            refused_at: now_ms(),
        };
        let changed = {
            let mut state = self.app.nodes.lock();
            let changed = state.refused.get(&node.id).is_none_or(|known| {
                (&known.host, known.protocol, &known.updater, known.role)
                    != (&node.host, node.protocol, &node.updater, node.role)
            });
            state.refused.insert(node.id.clone(), node);
            changed
        };
        if changed {
            self.app.updates_changed();
        }
    }

    /// Tell the sender of an updater message that it was not relayed.
    fn refuse_updater(&self, id: Option<&str>, code: pirc_protocol::updater::RefusalCode) {
        self.send(pirc_protocol::updater::refusal_frame(id, code));
    }

    /// One frame on an update-only link: updater messages and heartbeats
    /// only. Everything else is ignored (and logged once for the link): the
    /// node protocols differ, so the Gateway cannot tell what it means, and
    /// nothing is dispatched to the node in return.
    fn handle_update_only(&mut self, message: Value) {
        let current = self
            .app
            .nodes
            .lock()
            .update_only
            .get(&self.node_id)
            .is_some_and(|connection| connection.link.id == self.link.id);
        if !current {
            return self.close(4000, "replaced by new connection");
        }
        match message.get("type").and_then(Value::as_str) {
            Some("heartbeat") => {
                self.touch(true);
                if let Some(connection) = self.app.nodes.lock().update_only.get_mut(&self.node_id) {
                    connection.node.last_seen_at = now_ms();
                }
                self.send(json!({ "type": "heartbeat_ack" }));
            }
            Some("updater") => {
                let id = message.get("id").and_then(Value::as_str).map(str::to_owned);
                match serde_json::from_value::<UpdaterEnvelope>(message) {
                    Ok(envelope) => self.relay(envelope),
                    Err(_) => self.refuse_updater(
                        id.as_deref(),
                        pirc_protocol::updater::RefusalCode::Invalid,
                    ),
                }
            }
            other => {
                if !self.ignored {
                    self.ignored = true;
                    // The frame's type is the node's text: not repeated.
                    crate::log::warn_event(
                        "node_frame_ignored",
                        format!(
                            "node {:?} sent {} on an update-only link; ignored (only updater messages are carried)",
                            self.node_id,
                            if other.is_some() {
                                "another frame"
                            } else {
                                "a frame without a type"
                            },
                        ),
                    )
                    .id("node", &self.node_id)
                    .emit();
                }
            }
        }
    }

    /// Pass an updater message on to the coordinator
    /// ([`crate::updates::relay`]).
    fn relay(&self, envelope: UpdaterEnvelope) {
        let speaks = {
            let state = self.app.nodes.lock();
            match (
                state.update_only.get(&self.node_id),
                state.connections.get(&self.node_id),
            ) {
                (Some(connection), _) => Some(connection.node.updater.envelope.clone()),
                (None, Some(connection)) => connection
                    .node
                    .updater
                    .as_ref()
                    .map(|updater| updater.envelope.clone()),
                (None, None) => None,
            }
        };
        // A node on an ordinary link that announced no envelope has no
        // participant to send for; its frame is not an updater message.
        let Some(speaks) = speaks else {
            return self.refuse_updater(
                Some(&envelope.id),
                pirc_protocol::updater::RefusalCode::Version,
            );
        };
        crate::updates::relay::from_node(
            &self.app,
            &self.node_id,
            &self.link,
            envelope,
            speaks,
            self.update_only.is_none(),
        );
    }

    fn register(&mut self, message: Value) {
        let mismatch = |protocol: Option<i64>| {
            format!(
                "node protocol {} != daemon {NODE_PROTOCOL_VERSION}",
                protocol.unwrap_or(1)
            )
        };
        // The envelope first, so an old node learns about the version.
        if message.get("type").and_then(Value::as_str) == Some("register") {
            let protocol = message.get("protocol");
            let integer = protocol.and_then(|value| {
                value.as_i64().or_else(|| {
                    value
                        .as_f64()
                        .filter(|f| f.fract() == 0.0)
                        .map(|f| f as i64)
                })
            });
            let envelope_ok = protocol.is_none() || integer.is_some();
            if envelope_ok && integer != Some(i64::from(NODE_PROTOCOL_VERSION)) {
                // The updater envelope is read from the raw frame before the
                // node protocol is checked: whatever else a node of another
                // protocol sends, a Gateway can tell whether it can be
                // updated (P69).
                let announced = UpdaterSupport::in_register(&message);
                let version = announced
                    .as_ref()
                    .and_then(|support| support.common(&ACCEPTED_ENVELOPE_VERSIONS));
                if let (Some(updater), Some(version)) = (announced.clone(), version) {
                    return self.open_update_only(&message, integer, updater, version);
                }
                self.remember_refused(&message, integer, announced.clone());
                return self.refuse_protocol(&mismatch(integer), announced.as_ref());
            }
        }
        let mut parsed = match serde_json::from_value::<NodeMessage>(message) {
            Ok(NodeMessage::Register(registration)) => registration,
            _ => return self.close(1008, "invalid registration"),
        };
        if let Some(limit) = registration_limit(&parsed) {
            return self.refuse_registration_limit(limit);
        }
        if !valid_registration(&parsed) {
            return self.close(1008, "invalid registration");
        }
        if parsed.protocol != Some(i64::from(NODE_PROTOCOL_VERSION)) {
            return self.refuse_protocol(&mismatch(parsed.protocol), parsed.updater.as_ref());
        }
        // A repository key the gateway would not store is not relayed to
        // browsers either; the workspace itself is still registered.
        for workspace in &mut parsed.workspaces {
            sanitize_repo(workspace);
            sanitize_ledger_key(workspace);
            if !self
                .app
                .mode(&workspace.mode)
                .is_some_and(|mode| mode.repository)
            {
                workspace.repo = None;
            }
        }
        if parsed
            .workspaces
            .iter()
            .any(|workspace| !parsed.modes.contains(&workspace.mode))
        {
            return self.close(1008, "workspace mode is not accepted by node");
        }
        if !self.app.accept_node_role(&self.node_id, parsed.role) {
            self.send(json!({
                "type": "registration_error",
                "status": 409,
                "code": "chat_node_exists",
                "message": "A different chat node is bound to this gateway. Release it in Settings → Devices and hosts first.",
            }));
            return self.close(4409, "chat_node_exists");
        }
        self.registered = true;
        let registry = &self.app.nodes;
        {
            let mut state = registry.lock();
            state.pending_registrations = state.pending_registrations.saturating_sub(1);
        }
        let machine = parsed
            .host
            .as_ref()
            .and_then(|host| host.machine.as_deref());
        if let Some(first) = registry.link_on_another_machine(&self.node_id, machine) {
            return self.refuse_duplicate(first);
        }
        let replaced = self.replace_previous_links();
        registry.lock().refused.remove(&self.node_id);
        self.touch(true);
        let stamp = now_ms();
        let node = ConnectedNode {
            host: parsed.host.and_then(sanitized_host),
            id: self.node_id.clone(),
            role: parsed.role,
            modes: parsed.modes,
            workspaces: parsed.workspaces,
            updater: parsed.updater,
            connected_at: stamp,
            last_seen_at: stamp,
            added: HashMap::new(),
        };
        // `registered` is queued before the node can be found for relays:
        // a node drops every frame that comes before it (the TS gateway sent
        // synchronously, so no request could overtake it).
        let frame = json!({
            "type": "registered",
            "nodeId": self.node_id,
            "models": self.app.public_models(),
            "mirrors": self.app.mirror_watermarks(&self.node_id),
        });
        self.send(frame);
        self.send(json!({"type":"modes", "modes":self.app.public_modes()}));
        {
            let mut state = registry.lock();
            state
                .seen
                .insert(self.node_id.clone(), OfflineNode::of(&node));
            state.connections.insert(
                self.node_id.clone(),
                Connection {
                    link: self.link.clone(),
                    node: node.clone(),
                },
            );
        }
        self.report_link(replaced);
        self.app.on_node_register(&node);
        // The Node gates and confines every pot work it hosts, also ones it
        // has no record of.
        let app = self.app.clone();
        let node_id = node.id.clone();
        tokio::spawn(async move {
            // Before its pot works: narrowing one applies the current list.
            crate::pots::command_domains::tell_node(&app, &node_id).await;
            crate::pots::delivery::tell_pot_works(&app, &node_id).await;
            crate::pots::browser_profiles::tell_node(&app, &node_id).await;
            // What waited for the chat node goes out, in order.
            crate::pots::replies::waiting_changed(&app);
            crate::pots::missed::host_back(&app, &node_id);
            crate::pots::cleanup::retry(&app).await;
            crate::trash::host_back(&app, &node_id).await;
            crate::workspace_removal::host_back(&app, &node_id).await;
            crate::pots::release_held(&app);
            // Devices revoked while it was away.
            crate::device_revocations::drain(&app, Some(&node_id), None).await;
        });
    }

    fn dispatch(&mut self, message: NodeMessage) {
        let app = &self.app;
        let node_id = self.node_id.as_str();
        match message {
            NodeMessage::Register(_) => {}
            NodeMessage::ModelStart {
                request_id,
                request,
                session,
            } => start_inference(app, node_id, &self.link, request_id, request, session),
            NodeMessage::ModelCancel { request_id } => {
                app.nodes.cancel_inference(node_id, &request_id);
            }
            NodeMessage::Heartbeat { host } => {
                let changed = {
                    let mut state = app.nodes.lock();
                    let changed = state
                        .connections
                        .get_mut(node_id)
                        .is_some_and(|connection| {
                            connection.node.last_seen_at = now_ms();
                            host.is_some_and(|host| connection.node.follow_chromium(host))
                        });
                    let heard = state
                        .connections
                        .get(node_id)
                        .map(|connection| connection.node.last_seen_at);
                    if let (Some(heard), Some(seen)) = (heard, state.seen.get_mut(node_id)) {
                        seen.last_seen_at = heard;
                    }
                    changed
                };
                // An open About page reads the new status again.
                if changed {
                    app.updates_changed();
                }
                self.send(json!({ "type": "heartbeat_ack" }));
            }
            NodeMessage::Response { request_id, data } => {
                receive_response(&app.nodes, node_id, self.link.id, request_id, data);
            }
            NodeMessage::Event { session_id, event } => {
                app.on_node_event(node_id, &session_id, event);
            }
            NodeMessage::Activity { sessions } => app.on_node_activity(node_id, &sessions),
            NodeMessage::AgentRequest {
                request_id,
                session_id,
                op,
                args,
            } => answer_agent(app, node_id, &self.link, request_id, session_id, op, args),
            NodeMessage::MemoryMirror {
                ledger_key,
                offset,
                end,
                reset,
                lines,
            } => {
                let result = app.on_mirror(
                    node_id,
                    &ledger_key,
                    offset,
                    end,
                    reset.unwrap_or(false),
                    &lines,
                );
                self.send(mirror_ack(&ledger_key, offset, end, result));
            }
            NodeMessage::TerminalFrame { stream_id, frame } => {
                let handlers = app
                    .nodes
                    .lock()
                    .streams
                    .get(&stream_id)
                    .filter(|stream| stream.node_id == node_id)
                    .map(|stream| stream.handlers.clone());
                if let Some(handlers) = handlers {
                    handlers.on_frame(frame.unwrap_or(Value::Null));
                }
            }
            NodeMessage::TerminalClosed {
                stream_id,
                code,
                reason,
            } => {
                let ours = app
                    .nodes
                    .lock()
                    .streams
                    .get(&stream_id)
                    .is_some_and(|stream| stream.node_id == node_id);
                if ours {
                    let code = u16::try_from(code).unwrap_or(1011);
                    app.nodes
                        .end_stream(&stream_id, false, Some((code, &reason)));
                }
            }
            NodeMessage::ReaderStart {
                request_id,
                session,
                url,
                final_url,
                title,
                text,
                links,
                question,
            } => start_reader(
                app,
                node_id,
                &self.link,
                request_id,
                session,
                crate::reader::Read {
                    url,
                    final_url,
                    title,
                    text,
                    links,
                    question,
                },
            ),
            NodeMessage::ReaderCancel { request_id } => {
                app.nodes.cancel_reader(node_id, &request_id);
            }
            NodeMessage::Updater(envelope) => self.relay(envelope),
        }
    }

    /// The socket ended.
    fn closed(&self) {
        let registry = &self.app.nodes;
        if !self.registered {
            let mut state = registry.lock();
            state.pending_registrations = state.pending_registrations.saturating_sub(1);
            return;
        }
        if self.update_only.is_some() {
            let current = {
                let mut state = registry.lock();
                let current = state
                    .update_only
                    .get(&self.node_id)
                    .is_some_and(|connection| connection.link.id == self.link.id);
                if current {
                    state.update_only.remove(&self.node_id);
                }
                current
            };
            if current {
                self.app.updates_changed();
            }
            return;
        }
        let (current, connected_at) = {
            let mut state = registry.lock();
            let current = state
                .connections
                .get(&self.node_id)
                .is_some_and(|connection| connection.link.id == self.link.id);
            let mut connected_at = None;
            if current {
                connected_at = state
                    .connections
                    .remove(&self.node_id)
                    .map(|connection| connection.node.connected_at);
                state.lost.insert(self.node_id.clone(), Instant::now());
            }
            (current, connected_at)
        };
        if current {
            let connected =
                connected_at.map_or(0, |at| u64::try_from(now_ms() - at).unwrap_or_default());
            crate::log::warn_event("node_link_lost", "a node link was lost")
                .id("node", &self.node_id)
                .field("durationMs", connected)
                .emit();
            registry.fail_node(&self.node_id);
            self.app.on_node_disconnect(&self.node_id);
        }
    }
}

fn agent_error(status: u16, code: &str, message: &str) -> (u16, Value) {
    (
        status,
        json!({ "error": { "code": code, "message": message } }),
    )
}

fn invalid_snapshot_chunk() -> ApiError {
    ApiError::new(502, "node_error", "Node sent an invalid chunked snapshot")
}

/// A response marked as one part of an opted-in snapshot; presence of the
/// marker key is enough to require the strict part schema.
fn has_snapshot_chunk_marker(data: &NodeHttpResponse) -> bool {
    data.body
        .as_ref()
        .and_then(Value::as_object)
        .is_some_and(|body| body.contains_key(SNAPSHOT_CHUNK_FIELD))
}

fn parse_snapshot_chunk(data: &mut NodeHttpResponse) -> Result<SnapshotChunkPart, ()> {
    if data.status != 200 {
        return Err(());
    }
    let body = data
        .body
        .as_mut()
        .and_then(Value::as_object_mut)
        .ok_or(())?;
    if body.len() != 1 {
        return Err(());
    }
    let part = body.remove(SNAPSHOT_CHUNK_FIELD).ok_or(())?;
    serde_json::from_value(part).map_err(|_| ())
}

fn snapshot_busy_error() -> ApiError {
    ApiError::new(
        503,
        "node_error",
        "Too many large snapshots in progress; try again",
    )
}

fn validate_snapshot_chunk_header(part: &SnapshotChunkPart) -> Result<usize, ()> {
    let total = usize::try_from(part.total_bytes).map_err(|_| ())?;
    let count = part.count as usize;
    if total == 0 || total > SNAPSHOT_CHUNK_MAX_BYTES {
        return Err(());
    }
    if count == 0 || count > SNAPSHOT_CHUNK_MAX_PARTS || count > total {
        return Err(());
    }
    if part.index as usize >= count {
        return Err(());
    }
    if part.data_base64.is_empty() {
        return Err(());
    }
    let max_encoded = SNAPSHOT_CHUNK_BYTES.div_ceil(3) * 4;
    if part.data_base64.len() > max_encoded {
        return Err(());
    }
    Ok(total)
}

fn snapshot_base64_limit(total: usize) -> usize {
    total.div_ceil(3) * 4 + 4 * SNAPSHOT_CHUNK_MAX_PARTS
}

fn decode_snapshot_chunk(part: &SnapshotChunkPart) -> Result<Vec<u8>, ()> {
    validate_snapshot_chunk_header(part)?;
    let decoded = STANDARD
        .decode(part.data_base64.as_bytes())
        .map_err(|_| ())?;
    if decoded.is_empty() || decoded.len() > SNAPSHOT_CHUNK_BYTES {
        return Err(());
    }
    Ok(decoded)
}

fn append_snapshot_chunk(
    progress: &mut ChunkProgress,
    part: &SnapshotChunkPart,
    decoded: Vec<u8>,
) -> Result<Option<Vec<u8>>, ()> {
    let total = usize::try_from(part.total_bytes).map_err(|_| ())?;
    let count = part.count as usize;
    match &mut progress.state {
        ChunkProgressState::Empty => {
            if part.index != 0 || decoded.len() > total || (count > 1 && decoded.len() == total) {
                return Err(());
            }
            if count == 1 {
                if decoded.len() != total {
                    return Err(());
                }
                Ok(Some(decoded))
            } else {
                progress.state = ChunkProgressState::Receiving {
                    count: part.count,
                    total_bytes: total,
                    next: 1,
                    buffer: decoded,
                };
                Ok(None)
            }
        }
        ChunkProgressState::Receiving {
            count: expected_count,
            total_bytes,
            next,
            buffer,
        } => {
            if part.count != *expected_count || total != *total_bytes || part.index != *next {
                return Err(());
            }
            let end = buffer.len().checked_add(decoded.len()).ok_or(())?;
            if end > *total_bytes {
                return Err(());
            }
            let last = *next as usize + 1 == count;
            if last {
                if end != *total_bytes {
                    return Err(());
                }
                buffer.extend_from_slice(&decoded);
                Ok(Some(std::mem::take(buffer)))
            } else {
                if end == *total_bytes {
                    return Err(());
                }
                buffer.extend_from_slice(&decoded);
                *next += 1;
                Ok(None)
            }
        }
    }
}

fn add_atomic_bounded(counter: &AtomicUsize, add: usize, max: usize) -> bool {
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

fn release_atomic(counter: &AtomicUsize, bytes: usize) {
    let _ = counter.fetch_update(Ordering::AcqRel, Ordering::Acquire, |current| {
        Some(current.saturating_sub(bytes))
    });
}

enum ChunkAction {
    Done,
    Failed(ApiError),
    Started {
        rx: mpsc::Receiver<SnapshotChunkPart>,
        budget: ChunkBudgetGuard,
    },
}

async fn run_snapshot_chunk_worker(
    registry: Arc<NodeRegistry>,
    request_id: String,
    node_id: String,
    link_id: u64,
    budget: ChunkBudgetGuard,
    mut parts: mpsc::Receiver<SnapshotChunkPart>,
) {
    let mut progress = Some(ChunkProgress {
        _budget: budget,
        state: ChunkProgressState::Empty,
    });
    loop {
        let Some(part) = parts.recv().await else {
            break;
        };
        let alive = {
            let state = registry.lock();
            state.requests.get(&request_id).is_some_and(|pending| {
                pending.node_id == node_id
                    && pending.link_id == link_id
                    && matches!(&pending.chunks, Some(ChunkTarget::Active { .. }))
            })
        };
        if !alive {
            break;
        }
        let current = progress.take().expect("chunk progress");
        let outcome = tokio::task::spawn_blocking(move || {
            let mut current = current;
            let step = decode_snapshot_chunk(&part)
                .and_then(|decoded| append_snapshot_chunk(&mut current, &part, decoded));
            match step {
                Ok(None) => (Some(current), None),
                Ok(Some(bytes)) => match serde_json::from_slice::<NodeHttpResponse>(&bytes) {
                    Ok(response) => (Some(current), Some(Ok(response))),
                    Err(_) => (None, Some(Err(()))),
                },
                Err(()) => (None, Some(Err(()))),
            }
        })
        .await;
        match outcome {
            Ok((Some(next), None)) => progress = Some(next),
            Ok((Some(done), Some(Ok(response)))) => {
                finish_pending(&registry, &request_id, &node_id, link_id, Ok(response));
                drop(done);
                return;
            }
            _ => {
                fail_pending(
                    &registry,
                    &request_id,
                    &node_id,
                    link_id,
                    invalid_snapshot_chunk(),
                );
                return;
            }
        }
    }
}

fn finish_pending(
    registry: &NodeRegistry,
    request_id: &str,
    node_id: &str,
    link_id: u64,
    result: ApiResult<NodeHttpResponse>,
) {
    let pending = {
        let mut state = registry.lock();
        let matching = state
            .requests
            .get(request_id)
            .is_some_and(|pending| pending.node_id == node_id && pending.link_id == link_id);
        if matching {
            state.requests.remove(request_id)
        } else {
            None
        }
    };
    if let Some(pending) = pending {
        let _ = pending.reply.send(result);
    }
}

fn fail_pending(
    registry: &NodeRegistry,
    request_id: &str,
    node_id: &str,
    link_id: u64,
    error: ApiError,
) {
    finish_pending(registry, request_id, node_id, link_id, Err(error));
}

fn receive_response(
    registry: &Arc<NodeRegistry>,
    node_id: &str,
    link_id: u64,
    request_id: String,
    mut data: NodeHttpResponse,
) {
    enum Target {
        Plain,
        Empty,
        Active,
    }
    let target = {
        let state = registry.lock();
        let Some(pending) = state.requests.get(&request_id) else {
            return;
        };
        if pending.node_id != node_id || pending.link_id != link_id {
            return;
        }
        match &pending.chunks {
            None => Target::Plain,
            Some(ChunkTarget::Empty) => Target::Empty,
            Some(ChunkTarget::Active { .. }) => Target::Active,
        }
    };
    if matches!(target, Target::Plain) {
        finish_pending(registry, &request_id, node_id, link_id, Ok(data));
        return;
    }
    if !has_snapshot_chunk_marker(&data) {
        // A normal answer (a small snapshot or an error) is valid only before
        // the first part; after that the multi-part response is malformed.
        if matches!(target, Target::Empty) {
            finish_pending(registry, &request_id, node_id, link_id, Ok(data));
        } else {
            fail_pending(
                registry,
                &request_id,
                node_id,
                link_id,
                invalid_snapshot_chunk(),
            );
        }
        return;
    }
    let part = match parse_snapshot_chunk(&mut data) {
        Ok(part) => part,
        Err(()) => {
            fail_pending(
                registry,
                &request_id,
                node_id,
                link_id,
                invalid_snapshot_chunk(),
            );
            return;
        }
    };
    let total = match validate_snapshot_chunk_header(&part) {
        Ok(total) => total,
        Err(()) => {
            fail_pending(
                registry,
                &request_id,
                node_id,
                link_id,
                invalid_snapshot_chunk(),
            );
            return;
        }
    };
    let action = (|| {
        let mut state = registry.lock();
        let Some(pending) = state.requests.get_mut(&request_id) else {
            return ChunkAction::Done;
        };
        if pending.node_id != node_id || pending.link_id != link_id {
            return ChunkAction::Done;
        }
        if pending.chunks.is_some() {
            pending.heard = tokio::time::Instant::now();
        }
        let Some(target) = pending.chunks.as_mut() else {
            return ChunkAction::Done;
        };
        match target {
            ChunkTarget::Empty => {
                if part.index != 0 {
                    return ChunkAction::Failed(invalid_snapshot_chunk());
                }
                let max_base64 = snapshot_base64_limit(total);
                if part.data_base64.len() > max_base64 {
                    return ChunkAction::Failed(invalid_snapshot_chunk());
                }
                let Some(budget) = registry.reserve_chunk_bytes(node_id, total) else {
                    return ChunkAction::Failed(snapshot_busy_error());
                };
                let (parts, rx) = mpsc::channel(SNAPSHOT_CHUNK_MAX_PARTS);
                let queued_base64 = part.data_base64.len();
                let count = part.count;
                if parts.try_send(part).is_err() {
                    return ChunkAction::Failed(invalid_snapshot_chunk());
                }
                *target = ChunkTarget::Active {
                    parts,
                    count,
                    total_bytes: total,
                    next: 1,
                    queued_base64,
                    max_base64,
                };
                ChunkAction::Started { rx, budget }
            }
            ChunkTarget::Active {
                parts,
                count,
                total_bytes,
                next,
                queued_base64,
                max_base64,
            } => {
                if part.index != *next
                    || part.count != *count
                    || total != *total_bytes
                    || *next >= *count
                {
                    return ChunkAction::Failed(invalid_snapshot_chunk());
                }
                let Some(queued) = queued_base64
                    .checked_add(part.data_base64.len())
                    .filter(|queued| *queued <= *max_base64)
                else {
                    return ChunkAction::Failed(invalid_snapshot_chunk());
                };
                if parts.try_send(part).is_err() {
                    return ChunkAction::Failed(invalid_snapshot_chunk());
                }
                *queued_base64 = queued;
                *next += 1;
                ChunkAction::Done
            }
        }
    })();
    match action {
        ChunkAction::Done => {}
        ChunkAction::Failed(error) => {
            fail_pending(registry, &request_id, node_id, link_id, error);
        }
        ChunkAction::Started { rx, budget } => {
            tokio::spawn(run_snapshot_chunk_worker(
                registry.clone(),
                request_id,
                node_id.to_owned(),
                link_id,
                budget,
                rx,
            ));
        }
    }
}

/// `^[a-z][a-zA-Z0-9]*(?:\.[a-z][a-zA-Z0-9]*)+$`
fn valid_op(op: &str) -> bool {
    let parts: Vec<&str> = op.split('.').collect();
    parts.len() >= 2
        && parts.iter().all(|part| {
            let mut bytes = part.bytes();
            bytes.next().is_some_and(|b| b.is_ascii_lowercase())
                && bytes.all(|b| b.is_ascii_alphanumeric())
        })
}

/// The op and args come from an agent: a bad value is answered with an
/// error, not treated as a protocol violation that closes the link.
fn answer_agent(
    app: &AppState,
    node_id: &str,
    link: &Arc<Link>,
    request_id: String,
    session_id: String,
    op: String,
    args: Option<Value>,
) {
    let reply = {
        let link = link.clone();
        move |(status, body): (u16, Value)| {
            if !link.outbox.is_open() {
                return;
            }
            let frame = json!({ "type": "agent_response", "requestId": request_id, "status": status, "body": body });
            if link.send(&frame, 0) == Err(SendFailure::TooLarge) {
                let (status, body) =
                    agent_error(413, "payload_too_large", "Gateway answer is too large");
                let _ = link.send(
                    &json!({ "type": "agent_response", "requestId": request_id, "status": status, "body": body }),
                    0,
                );
            }
        }
    };
    // Measured before the lock: the arguments can be large.
    let args_bytes = args.as_ref().map_or(0, |args| args.to_string().len());
    {
        let mut state = app.nodes.lock();
        let in_flight = state.agent_requests.get(node_id).copied().unwrap_or(0);
        if in_flight >= MAX_AGENT_REQUESTS {
            drop(state);
            return reply(agent_error(
                429,
                "too_many_requests",
                "Too many gateway requests are in flight for this node",
            ));
        }
        if op.chars().count() > AGENT_OP_MAX_LENGTH || !valid_op(&op) {
            drop(state);
            return reply(agent_error(
                400,
                "invalid_input",
                "A gateway operation is named like area.action",
            ));
        }
        if args_bytes > AGENT_REQUEST_MAX_BYTES {
            drop(state);
            return reply(agent_error(
                413,
                "payload_too_large",
                "Gateway request arguments are too large",
            ));
        }
        state
            .agent_requests
            .insert(node_id.to_owned(), in_flight + 1);
    }
    let app = app.clone();
    let node_id = node_id.to_owned();
    tokio::spawn(async move {
        let args = args.unwrap_or_else(|| json!({}));
        let answer = tokio::spawn({
            let app = app.clone();
            let node_id = node_id.clone();
            async move { crate::agent_ops::run(&app, &node_id, &session_id, &op, args).await }
        })
        .await
        .unwrap_or_else(|_| agent_error(500, "internal_error", "The gateway operation failed"));
        {
            let mut state = app.nodes.lock();
            let left = state.agent_requests.get(&node_id).copied().unwrap_or(1) - 1;
            if left > 0 {
                state.agent_requests.insert(node_id.clone(), left);
            } else {
                state.agent_requests.remove(&node_id);
            }
        }
        reply(answer);
    });
}

fn reader_too_large() -> pirc_protocol::ReaderError {
    pirc_protocol::ReaderError {
        code: "reader_failed".to_owned(),
        message: "The digest is too large to send".to_owned(),
    }
}

/// Serialize a reader end frame before taking the registry lock.
fn reader_end_text(
    request_id: &str,
    result: Result<pirc_protocol::ReaderDigest, pirc_protocol::ReaderError>,
) -> Option<String> {
    serde_json::to_value(pirc_protocol::GatewayMessage::ReaderEnd {
        request_id: request_id.to_owned(),
        result,
    })
    .ok()
    .map(|frame| frame.to_string())
}

/// Queue a pre-serialized reader end frame.
fn enqueue_reader_end(link: &Link, text: String) -> Result<(), SendFailure> {
    if text.len() > NODE_FRAME_MAX_BYTES {
        return Err(SendFailure::TooLarge);
    }
    if link.outbox.buffered() + text.len() > NODE_SEND_BUFFER_MAX_BYTES {
        return Err(SendFailure::Backpressure);
    }
    if link.outbox.send(text) {
        Ok(())
    } else {
        Err(SendFailure::Failed)
    }
}

/// Answer a node's [`NodeMessage::ReaderStart`]. An answer that cannot be
/// queued closes the link, as for inference, so the node's read fails at
/// once instead of waiting for an answer that never comes.
fn send_reader_end(
    link: &Link,
    request_id: &str,
    result: Result<pirc_protocol::ReaderDigest, pirc_protocol::ReaderError>,
) {
    if !link.outbox.is_open() {
        return;
    }
    let mut sent = match reader_end_text(request_id, result) {
        Some(text) => enqueue_reader_end(link, text),
        None => Err(SendFailure::Failed),
    };
    if sent == Err(SendFailure::TooLarge) {
        sent = match reader_end_text(request_id, Err(reader_too_large())) {
            Some(text) => enqueue_reader_end(link, text),
            None => Err(SendFailure::Failed),
        };
    }
    if sent.is_err() {
        link.close(1013, "inference buffer limit");
    }
}

/// Run the reader for a page `node_id` read for its session `session`
/// ([`crate::reader::run`]) and answer with [`pirc_protocol::GatewayMessage::ReaderEnd`].
/// The run ends with the node's link.
fn start_reader(
    app: &AppState,
    node_id: &str,
    link: &Arc<Link>,
    request_id: String,
    session: String,
    read: crate::reader::Read,
) {
    let key = (node_id.to_owned(), request_id);
    let mut state = app.nodes.lock();
    if state.readers.contains_key(&key) {
        drop(state);
        return link.close(1008, "duplicate reader request");
    }
    let running = state
        .readers
        .values()
        .filter(|running| running.node_id == node_id)
        .count();
    if running >= crate::reader::READS_PER_NODE_MAX {
        drop(state);
        return send_reader_end(
            link,
            &key.1,
            Err(pirc_protocol::ReaderError {
                code: "limit_exceeded".to_owned(),
                message: "Too many pages are being read on this node".to_owned(),
            }),
        );
    }
    // Registered before the task can finish, under the same lock.
    let (stop, stopped) = tokio::sync::watch::channel(false);
    tokio::spawn({
        let app = app.clone();
        let link = link.clone();
        let key = key.clone();
        let identity = stop.clone();
        async move {
            // Whether this run took its own entry before recording the
            // digest; `None` when it ended before that.
            let claimed = std::sync::OnceLock::new();
            let claim = || {
                let ours = app.nodes.claim_reader(&key, &identity);
                let _ = claimed.set(ours);
                ours
            };
            let result = crate::reader::run(&app, &key.0, &session, read, stopped, claim).await;
            match claimed.get().copied() {
                Some(false) => {}
                Some(true) => app
                    .nodes
                    .finish_reader(&key, &identity, true, &link, result),
                None => app
                    .nodes
                    .finish_reader(&key, &identity, false, &link, result),
            }
        }
    });
    state.readers.insert(
        key,
        RunningRead {
            node_id: node_id.to_owned(),
            stop,
            claimed: false,
        },
    );
}

/// Serialize an inference event with its request id before taking the
/// registry lock.
fn inference_text(request_id: &str, mut event: Value) -> String {
    event["requestId"] = json!(request_id);
    event.to_string()
}

/// Queue a pre-serialized inference frame.
fn enqueue_inference(link: &Link, text: String) -> bool {
    if !link.outbox.is_open()
        || text.len() > NODE_FRAME_MAX_BYTES
        || link.outbox.buffered() + text.len() > INFERENCE_BUFFER_MAX_BYTES
    {
        return false;
    }
    link.outbox.send(text)
}

/// Send an inference event to the node, tagged with its request id;
/// `false` when the link is gone or the frame would not fit.
fn send_inference(link: &Link, request_id: &str, event: Value) -> bool {
    enqueue_inference(link, inference_text(request_id, event))
}

fn model_error(code: &str) -> Value {
    json!({ "type": "model_error", "code": code })
}

fn start_inference(
    app: &AppState,
    node_id: &str,
    link: &Arc<Link>,
    request_id: String,
    request: InferenceRequest,
    node_session: String,
) {
    let key = (node_id.to_owned(), request_id.clone());
    // A pot's request is admitted before it leaves, holding an upper bound
    // against its pot and owner caps until the answer is recorded. Done
    // before the link state is locked: admission takes the database lock.
    let reservation = match crate::usage::admission::begin(app, node_id, &node_session, &request) {
        Ok(reservation) => reservation,
        Err(error) => {
            let code = if error.code == "budget_exhausted" {
                "budget_exhausted"
            } else {
                "inference_failed"
            };
            if !send_inference(link, &request_id, model_error(code)) {
                link.close(1013, "inference buffer limit");
            }
            return;
        }
    };
    // Measured before the lock: a request can be several megabytes.
    let request_bytes = serde_json::to_string(&request).map_or(usize::MAX, |text| text.len());
    let mut state = app.nodes.lock();
    // A duplicate ID must never replace or route into another active stream.
    if state.inferences.contains_key(&key) {
        drop(state);
        crate::usage::admission::cancel(app, reservation.as_ref());
        return link.close(1008, "duplicate inference request");
    }
    let per_node = state
        .inferences
        .values()
        .filter(|running| running.node_id == node_id)
        .count();
    if state.inferences.len() >= INFERENCE_MAX_TOTAL
        || per_node >= INFERENCE_MAX_REQUESTS
        || request_bytes > INFERENCE_REQUEST_MAX_BYTES
    {
        drop(state);
        crate::usage::admission::cancel(app, reservation.as_ref());
        if !send_inference(link, &request_id, model_error("limit_exceeded")) {
            link.close(1013, "inference buffer limit");
        }
        return;
    }
    // Registered before the task can finish, under the same lock.
    let (stop, mut stopped) = tokio::sync::watch::channel(false);
    tokio::spawn({
        let app = app.clone();
        let link = link.clone();
        let key = key.clone();
        let stop = stop.clone();
        async move {
            let identity = stop.clone();
            let mut stop = Some(stop);
            let mut bytes = 0usize;
            let mut on_delta = |delta: &AssistantDelta, _: &AssistantMessage| {
                if stop.as_ref().is_none_or(|sender| *sender.borrow()) {
                    return;
                }
                let text = inference_text(&key.1, json!({ "type": "model_delta", "delta": delta }));
                bytes = bytes.saturating_add(text.len());
                if bytes > INFERENCE_STREAM_MAX_BYTES {
                    if let Some(stop) = stop.take() {
                        stop.send_replace(true);
                    }
                    return;
                }
                let sent = app.nodes.send_inference_delta(&key, &identity, &link, text);
                if sent == Some(false)
                    && let Some(stop) = stop.take()
                {
                    stop.send_replace(true);
                }
            };
            let ran = run_charged(
                &app,
                &key.0,
                &node_session,
                &request,
                reservation.as_ref(),
                &mut on_delta,
                async move {
                    let _ = stopped.wait_for(|stop| *stop).await;
                },
                INFERENCE_TIMEOUT,
                true,
            )
            .await;
            let event = match ran {
                Charged::Answered(message) => {
                    json!({ "type": "model_end", "message": Message::Assistant(*message) })
                }
                Charged::Stopped => model_error("limit_exceeded"),
                Charged::TimedOut => model_error("timeout"),
            };
            app.nodes.finish_inference(&key, &identity, &link, event);
        }
    });
    state.inferences.insert(
        key,
        Running {
            node_id: node_id.to_owned(),
            stop,
        },
    );
}

/// How a charged model request ended ([`run_charged`]).
pub(crate) enum Charged {
    /// The provider answered (an error answer included).
    Answered(Box<AssistantMessage>),
    /// `stopped` fired first: reported usage is recorded, or its upper bound
    /// stays an unknown charge when nothing was reported.
    Stopped,
    /// It ran past its timeout: reported usage is recorded, or its upper bound
    /// stays an unknown charge when nothing was reported.
    TimedOut,
}

/// The line of a model request that failed or timed out.
fn model_request_line(
    app: &AppState,
    node_id: &str,
    node_session: &str,
    request: &InferenceRequest,
    started: Instant,
    timed_out: bool,
) -> crate::log::Line {
    let session: Option<String> = app
        .db
        .lock()
        .query_row(
            "SELECT id FROM sessions WHERE node_id=?1 AND pi_session_id=?2",
            [node_id, node_session],
            |row| row.get(0),
        )
        .ok();
    let line = if timed_out {
        crate::log::warn_event("model_request_timed_out", "a model request timed out")
    } else {
        crate::log::warn_event("model_request_failed", "a model request failed")
    };
    line.id("node", node_id)
        .maybe_id("session", session)
        .id("nodeSession", node_session)
        .name("provider", &request.provider_name)
        .name("model", &request.model_id)
        .field("purpose", request.purpose.as_str())
        .duration(started.elapsed())
}

/// The latest usage the provider reported, before any content delta or at one.
struct ObservedUsage(Mutex<Option<Usage>>);

impl ObservedUsage {
    /// Keep the latest nonzero report. Empty partial snapshots after a real
    /// report never reset it; an identical report copies nothing.
    fn set(&self, usage: &Usage) {
        if !crate::usage::reported(usage) {
            return;
        }
        let mut current = self.0.lock().unwrap_or_else(|error| error.into_inner());
        if current.as_ref() != Some(usage) {
            *current = Some(usage.clone());
        }
    }

    fn take(&self) -> Option<Usage> {
        self.0
            .lock()
            .unwrap_or_else(|error| error.into_inner())
            .take()
    }
}

/// Use the latest nonzero report once when an aborted or failed final message
/// unexpectedly carries no usage. A valid final usage or another stop reason
/// keeps the existing behavior.
fn carried_usage(message: &AssistantMessage, observed: &ObservedUsage) -> Option<Usage> {
    if crate::usage::reported(&message.usage)
        || !matches!(
            message.stop_reason,
            pirc_protocol::StopReason::Error | pirc_protocol::StopReason::Aborted
        )
    {
        return None;
    }
    observed.take().filter(crate::usage::reported)
}

/// Records and settles one inference request exactly once. If its future is
/// dropped before an outcome branch runs (an abort), `Drop` still settles it
/// as interrupted.
struct Settlement<'a> {
    app: &'a AppState,
    node_id: &'a str,
    node_session: &'a str,
    request: &'a InferenceRequest,
    reservation: Option<&'a crate::usage::admission::Reservation>,
    observed: Arc<ObservedUsage>,
    terms: crate::usage::Terms,
    settled: bool,
}

impl Settlement<'_> {
    fn answered(&mut self, message: &AssistantMessage) {
        if self.settled {
            return;
        }
        self.settled = true;
        // A failed or aborted final message can arrive without usage even
        // though a previous report exists. Use that report once, keeping the
        // final outcome; a message with valid final usage is unchanged.
        let carried = carried_usage(message, &self.observed);
        if let Some(usage) = carried {
            crate::usage::record_usage(
                self.app,
                &self.terms,
                self.node_id,
                self.node_session,
                self.request,
                &usage,
                message.stop_reason,
            );
            if let Some(reservation) = self.reservation {
                crate::usage::admission::finish_interrupted(
                    self.app,
                    Some(reservation),
                    Some(&usage),
                );
            }
        } else {
            crate::usage::record(
                self.app,
                &self.terms,
                self.node_id,
                self.node_session,
                self.request,
                message,
            );
            if let Some(reservation) = self.reservation {
                crate::usage::admission::finish(self.app, reservation, message);
            }
        }
    }

    fn interrupted(&mut self) {
        if self.settled {
            return;
        }
        self.settled = true;
        let usage = self.observed.take();
        if let Some(usage) = usage.as_ref().filter(|usage| crate::usage::reported(usage)) {
            crate::usage::record_aborted(
                self.app,
                &self.terms,
                self.node_id,
                self.node_session,
                self.request,
                usage,
            );
        }
        crate::usage::admission::finish_interrupted(self.app, self.reservation, usage.as_ref());
    }
}

impl Drop for Settlement<'_> {
    fn drop(&mut self) {
        self.interrupted();
    }
}

/// Run `request`, already admitted with `reservation`
/// ([`crate::usage::admission::begin`]), for Node session `node_session`,
/// within `timeout` and charge it: an answer is recorded in the usage ledger
/// and replaces the reservation; a stopped or timed-out request records the
/// usage it already reported, or keeps its upper bound as an unknown charge
/// when none was reported. With `reset_on_progress`, genuine stream progress
/// restarts the timeout; otherwise it is a total deadline. Shared by an
/// agent's model request ([`INFERENCE_TIMEOUT`]) and the reader
/// ([`crate::reader`]), so both are charged the same way.
#[allow(clippy::too_many_arguments)]
pub(crate) async fn run_charged(
    app: &AppState,
    node_id: &str,
    node_session: &str,
    request: &InferenceRequest,
    reservation: Option<&crate::usage::admission::Reservation>,
    on_delta: &mut (dyn FnMut(&AssistantDelta, &AssistantMessage) + Send),
    stopped: impl std::future::Future<Output = ()>,
    timeout: Duration,
    reset_on_progress: bool,
) -> Charged {
    let started = Instant::now();
    let (progress, mut progress_rx) = tokio::sync::watch::channel(0_u64);
    let mut progress_open = true;
    let observed = Arc::new(ObservedUsage(Mutex::new(None)));
    let mut on_delta = {
        let observed = observed.clone();
        let mut last_delta_usage: Option<Usage> = None;
        move |delta: &AssistantDelta, partial: &AssistantMessage| {
            if crate::usage::reported(&partial.usage)
                && last_delta_usage.as_ref() != Some(&partial.usage)
            {
                last_delta_usage = Some(partial.usage.clone());
                observed.set(&partial.usage);
            }
            on_delta(delta, partial);
            if reset_on_progress && is_inference_progress(delta) {
                progress.send_modify(|version| *version = version.wrapping_add(1));
            }
        }
    };
    let mut on_usage = {
        let observed = observed.clone();
        move |usage: &Usage| observed.set(usage)
    };
    let terms = crate::usage::Terms {
        pricing: crate::usage::pricing(app, &request.provider_name, &request.model_id),
        causal_root: reservation.and_then(|reservation| reservation.root_id.clone()),
    };
    let run = app.inference.run_with_usage(
        app.backends.as_ref(),
        request,
        node_id,
        &mut on_delta,
        &mut on_usage,
    );
    let mut settlement = Settlement {
        app,
        node_id,
        node_session,
        request,
        reservation,
        observed,
        terms,
        settled: false,
    };
    tokio::pin!(run);
    let stopped = stopped;
    tokio::pin!(stopped);
    let deadline = tokio::time::sleep(timeout);
    tokio::pin!(deadline);
    loop {
        tokio::select! {
            biased;
            () = &mut stopped => {
                settlement.interrupted();
                break Charged::Stopped;
            }
            message = &mut run => {
                settlement.answered(&message);
                if message.stop_reason == pirc_protocol::StopReason::Error {
                    // The class of the error, never its text.
                    let (code, status) = crate::log::model_error_class(
                        message.error_message.as_deref().unwrap_or_default(),
                    );
                    let line =
                        model_request_line(app, node_id, node_session, request, started, false)
                            .code(code);
                    match status {
                        Some(status) => line.field("status", status).emit(),
                        None => line.emit(),
                    }
                }
                break Charged::Answered(Box::new(message));
            }
            () = &mut deadline => {
                model_request_line(app, node_id, node_session, request, started, true)
                    .code("timeout")
                    .emit();
                settlement.interrupted();
                break Charged::TimedOut;
            }
            changed = progress_rx.changed(), if progress_open => {
                if changed.is_err() {
                    progress_open = false;
                } else {
                    progress_rx.borrow_and_update();
                    deadline
                        .as_mut()
                        .reset(tokio::time::Instant::now() + timeout);
                }
            }
        }
    }
}

#[cfg(test)]
mod inference_tests;
#[cfg(test)]
mod offline_tests;
#[cfg(test)]
mod update_only_tests;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_host_report_the_gateway_cannot_show_is_dropped() {
        let good = pirc_protocol::HostReport::this_binary(1);
        assert!(valid_host(&good));
        for bad in [
            pirc_protocol::HostReport {
                platform: "linux x86_64".into(),
                ..good.clone()
            },
            pirc_protocol::HostReport {
                version: String::new(),
                ..good.clone()
            },
            pirc_protocol::HostReport {
                install_kind: "k".repeat(33),
                ..good.clone()
            },
            pirc_protocol::HostReport {
                schema: -1,
                ..good.clone()
            },
        ] {
            assert!(!valid_host(&bad), "{bad:?}");
        }
    }

    /// Register a node that sends `host` (when given) and return what the
    /// Gateway lists for it, or `None` when it was not registered.
    fn register_with_host(
        app: &AppState,
        node_id: &str,
        host: Option<Value>,
    ) -> Option<ConnectedNode> {
        registered_session(app, node_id, host).1
    }

    /// The session of a node that registered with `host`, and what the
    /// Gateway lists for it.
    fn registered_session(
        app: &AppState,
        node_id: &str,
        host: Option<Value>,
    ) -> (LinkSession, Option<ConnectedNode>) {
        let (outbox, receiver) = Outbox::detached();
        // The frames a test does not look at.
        std::mem::forget(receiver);
        let mut session = LinkSession {
            app: app.clone(),
            node_id: node_id.to_owned(),
            link: Arc::new(Link { id: 1, outbox }),
            registered: false,
            update_only: None,
            ignored: false,
            seen: Arc::new(Mutex::new((Instant::now(), false))),
        };
        let mut frame = json!({ "type": "register", "role": "node",
            "protocol": NODE_PROTOCOL_VERSION, "modes": [], "workspaces": [] });
        if let Some(host) = host {
            frame["host"] = host;
        }
        session.register(frame);
        let node = app.nodes.list().into_iter().find(|node| node.id == node_id);
        (session, node)
    }

    /// Registering sends the node the owner's command domains over its link.
    #[tokio::test]
    async fn a_registering_node_is_sent_the_command_domains() {
        let (app, _dir) = crate::test_support::app_with_models(json!({}));
        app.db
            .lock()
            .execute(
                "INSERT INTO pot_command_domains(owner_user,domains_json,revision,updated_at)
                 VALUES('alice','[\"docs.example.com\"]',2,1)",
                [],
            )
            .unwrap();
        let (outbox, mut receiver) = Outbox::detached();
        let mut session = LinkSession {
            app: app.clone(),
            node_id: "node-a".to_owned(),
            link: Arc::new(Link { id: 1, outbox }),
            registered: false,
            update_only: None,
            ignored: false,
            seen: Arc::new(Mutex::new((Instant::now(), false))),
        };
        session.register(json!({ "type": "register", "role": "node",
            "protocol": NODE_PROTOCOL_VERSION, "modes": [], "workspaces": [] }));
        let sent = tokio::time::timeout(Duration::from_secs(5), async {
            while let Some(frame) = receiver.recv().await {
                let crate::ws::Outgoing::Text(text) = frame else {
                    continue;
                };
                if text.contains("/api/pot-command-domains") {
                    return Some(text);
                }
            }
            None
        })
        .await
        .expect("the list is sent")
        .expect("the link stays open");
        assert!(sent.contains("docs.example.com"), "{sent}");
    }

    /// The host report only tells update checks what a node runs: one that
    /// is missing a field or has a wrong type is dropped, and the node still
    /// registers, listed as "version unknown".
    #[tokio::test]
    async fn a_broken_host_report_leaves_the_node_registered_without_a_version() {
        let (app, _dir) = crate::test_support::app_with_models(json!({}));
        let good = serde_json::to_value(pirc_protocol::HostReport::this_binary(7)).unwrap();
        let node = register_with_host(&app, "node-good", Some(good)).expect("registered");
        assert_eq!(node.host, Some(pirc_protocol::HostReport::this_binary(7)));
        let broken = [
            json!({ "version": "x" }),
            json!({}),
            json!({ "version": 1, "platform": "linux-x86_64", "schema": 7,
                "installKind": "archive" }),
            json!({ "version": "x", "platform": "linux-x86_64", "schema": "7",
                "installKind": "archive" }),
            json!(null),
            json!("0.10.0"),
            json!([1, 2]),
        ];
        for (index, host) in broken.into_iter().enumerate() {
            let id = format!("node-broken-{index}");
            let node = register_with_host(&app, &id, Some(host.clone()))
                .unwrap_or_else(|| panic!("{host} stopped the registration"));
            assert_eq!(node.host, None, "{host}");
        }
        let node = register_with_host(&app, "node-silent", None).expect("registered");
        assert_eq!(node.host, None);
    }

    /// The machine hash (P77) is listed as the node sent it when it has the
    /// shape of a SHA-256, and left out otherwise; the rest of the report
    /// stays. A signed-in user reads it from `/api/nodes`, nobody else.
    #[tokio::test]
    async fn a_machine_hash_is_listed_only_when_it_has_the_shape_of_one() {
        use axum::body::to_bytes;
        use tower::ServiceExt;
        let (app, _dir) = crate::request_shape::tests::fixture();
        let hash = "0123456789abcdef".repeat(4);
        let host = |machine: Value| {
            let mut host = serde_json::to_value(pirc_protocol::HostReport::this_binary(7)).unwrap();
            host["machine"] = machine;
            host
        };
        let node =
            register_with_host(&app, "machine-good", Some(host(json!(hash)))).expect("registered");
        assert_eq!(node.host.and_then(|host| host.machine), Some(hash.clone()));
        for (index, bad) in [
            json!("0123"),
            json!("A".repeat(64)),
            json!(format!("{hash}0")),
            json!("g".repeat(64)),
            json!(7),
            Value::Null,
        ]
        .into_iter()
        .enumerate()
        {
            let node = register_with_host(&app, &format!("machine-bad-{index}"), Some(host(bad)))
                .expect("registered");
            let kept = node.host.expect("the rest of the report is kept");
            assert_eq!(kept.machine, None);
            assert_eq!(kept.platform, pirc_protocol::host::platform());
        }
        let plain = serde_json::to_value(pirc_protocol::HostReport::this_binary(7)).unwrap();
        register_with_host(&app, "machine-none", Some(plain)).expect("registered");
        register_with_host(&app, "machine-silent", None).expect("registered");

        let get = |user: Option<&str>| {
            let request = axum::http::Request::builder()
                .header(crate::capabilities::HEADER, "test/2")
                .uri("/api/nodes")
                .header("host", "a.example")
                .header("origin", "https://a.example")
                .extension(axum::extract::ConnectInfo(
                    "127.0.0.1:40000".parse::<std::net::SocketAddr>().unwrap(),
                ));
            let request = match user {
                Some(user) => request.header("x-pirc-user", user),
                None => request,
            };
            crate::app::router(app.clone())
                .oneshot(request.body(axum::body::Body::empty()).unwrap())
        };
        let response = get(Some(crate::request_shape::tests::USER)).await.unwrap();
        assert_eq!(response.status(), 200);
        let bytes = to_bytes(response.into_body(), 1024 * 1024).await.unwrap();
        let listed: Value = serde_json::from_slice(&bytes).unwrap();
        let machine = |id: &str| {
            listed["nodes"]
                .as_array()
                .unwrap()
                .iter()
                .find(|node| node["id"] == id)
                .unwrap_or_else(|| panic!("{id} is listed"))
                .get("machine")
                .cloned()
        };
        assert_eq!(machine("machine-good"), Some(json!(hash)));
        for id in [
            "machine-bad-0",
            "machine-bad-1",
            "machine-bad-2",
            "machine-bad-3",
            "machine-bad-4",
            "machine-bad-5",
            "machine-none",
            "machine-silent",
        ] {
            assert_eq!(machine(id), None, "{id}");
        }
        let anonymous = get(None).await.unwrap();
        assert!(!anonymous.status().is_success(), "{}", anonymous.status());
    }

    /// The Chromium part of the host report (P53) is kept when it is valid
    /// and dropped alone when it is not: the node keeps its version.
    #[tokio::test]
    async fn a_chromium_report_that_cannot_be_shown_is_dropped_alone() {
        use pirc_protocol::{ChromiumReport, ChromiumStatus};
        let (app, _dir) = crate::test_support::app_with_models(json!({}));
        let report = |minimum: &str, version: Option<&str>| ChromiumReport {
            minimum: minimum.into(),
            version: version.map(Into::into),
            status: ChromiumStatus::TooOld,
        };
        let register = |id: &str, chromium: ChromiumReport| {
            let host = pirc_protocol::HostReport::this_binary(7).with_chromium(chromium);
            register_with_host(&app, id, Some(serde_json::to_value(host).unwrap()))
                .expect("registered")
        };
        let good = report("131.0.6778.0", Some("120.0.6099.109"));
        assert_eq!(
            register("chromium-good", good.clone())
                .host
                .unwrap()
                .chromium,
            Some(good)
        );
        for (index, bad) in [
            report("131", None),
            report("131.0.6778.0", Some("not a version")),
            report("131.0.6778.0", Some("1.2.3.4.5")),
            report("131.0.6778.0", Some(&"9".repeat(40))),
        ]
        .into_iter()
        .enumerate()
        {
            let node = register(&format!("chromium-bad-{index}"), bad.clone());
            let host = node
                .host
                .unwrap_or_else(|| panic!("{bad:?} dropped the host"));
            assert_eq!(host.chromium, None, "{bad:?}");
            assert_eq!(host.version, pirc_protocol::host::PRODUCT_VERSION);
        }
        let plain = serde_json::to_value(pirc_protocol::HostReport::this_binary(7)).unwrap();
        let node = register_with_host(&app, "chromium-silent", Some(plain)).expect("registered");
        assert_eq!(node.host.unwrap().chromium, None);
    }

    /// A heartbeat that carries a host report (P53) replaces the node's
    /// stored Chromium status while it stays connected, tells open About
    /// pages once, and is checked as the registration's is: a malformed one
    /// is ignored and the link stays open.
    #[tokio::test]
    async fn a_heartbeat_with_a_chromium_status_replaces_the_stored_one() {
        use pirc_protocol::{ChromiumReport, ChromiumStatus};
        let (app, _dir) = crate::test_support::app_with_models(json!({}));
        let report = |version: &str, status| ChromiumReport {
            minimum: "131.0.6778.0".into(),
            version: Some(version.into()),
            status,
        };
        let host = |chromium: ChromiumReport| {
            serde_json::to_value(pirc_protocol::HostReport::this_binary(7).with_chromium(chromium))
                .unwrap()
        };
        let old = report("120.0.6099.109", ChromiumStatus::TooOld);
        let (mut session, node) = registered_session(&app, "follow", Some(host(old.clone())));
        assert_eq!(node.unwrap().host.unwrap().chromium, Some(old.clone()));
        let hints = Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let _guard = app.hints.updates.add((), {
            let hints = hints.clone();
            Arc::new(move || {
                hints.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
            })
        });
        let stored = || {
            app.nodes
                .list()
                .into_iter()
                .find(|node| node.id == "follow")
                .and_then(|node| node.host)
        };
        let heartbeat = |session: &mut LinkSession, frame: Value| {
            session.handle(Received::Text(frame.to_string()));
        };

        // The admin upgraded Chromium: the new status replaces the old one.
        let new = report("140.0.7339.80", ChromiumStatus::Ok);
        heartbeat(
            &mut session,
            json!({ "type": "heartbeat", "host": host(new.clone()) }),
        );
        assert_eq!(stored().unwrap().chromium, Some(new.clone()));
        assert_eq!(hints.load(std::sync::atomic::Ordering::SeqCst), 1);
        // The same status again changes nothing and tells nobody.
        heartbeat(
            &mut session,
            json!({ "type": "heartbeat", "host": host(new.clone()) }),
        );
        // A plain heartbeat is still a heartbeat.
        heartbeat(&mut session, json!({ "type": "heartbeat" }));
        assert_eq!(hints.load(std::sync::atomic::Ordering::SeqCst), 1);

        // A report that is not valid is ignored, and the link stays open.
        let mut wrong_version = host(new.clone());
        wrong_version["chromium"]["version"] = json!("not a version");
        let mut no_chromium = host(new.clone());
        no_chromium.as_object_mut().unwrap().remove("chromium");
        for bad in [
            json!(null),
            json!("host"),
            json!({ "version": "x" }),
            wrong_version,
            no_chromium,
            host(report("1.2.3", ChromiumStatus::Ok)),
        ] {
            heartbeat(&mut session, json!({ "type": "heartbeat", "host": bad }));
            assert_eq!(stored().unwrap().chromium, Some(new.clone()), "{bad}");
            assert!(session.link.outbox.is_open(), "{bad} closed the link");
        }
        assert_eq!(hints.load(std::sync::atomic::Ordering::SeqCst), 1);
        // Only the Chromium part follows: the rest of the report stays.
        let mut other = host(old.clone());
        other["version"] = json!("9.9.9");
        heartbeat(&mut session, json!({ "type": "heartbeat", "host": other }));
        let host = stored().unwrap();
        assert_eq!(host.chromium, Some(old));
        assert_eq!(host.version, pirc_protocol::host::PRODUCT_VERSION);
    }

    /// A node that registered without a usable report stays "version
    /// unknown": a heartbeat does not make one.
    #[tokio::test]
    async fn a_heartbeat_does_not_give_a_node_without_a_report_one() {
        let (app, _dir) = crate::test_support::app_with_models(json!({}));
        let (mut session, node) = registered_session(&app, "silent", None);
        assert!(node.unwrap().host.is_none());
        let chromium = pirc_protocol::ChromiumReport {
            minimum: "131.0.6778.0".into(),
            version: None,
            status: pirc_protocol::ChromiumStatus::Unavailable,
        };
        let host = pirc_protocol::HostReport::this_binary(7).with_chromium(chromium);
        session.handle(Received::Text(
            json!({ "type": "heartbeat", "host": host }).to_string(),
        ));
        assert!(session.link.outbox.is_open());
        let node = app.nodes.list().into_iter().find(|n| n.id == "silent");
        assert!(node.unwrap().host.is_none());
    }

    #[test]
    fn pending_requests_are_counted_per_node() {
        let mut state = State::default();
        for (index, node_id) in ["a", "a", "b"].into_iter().enumerate() {
            let (reply, _) = oneshot::channel();
            state.requests.insert(
                index.to_string(),
                Pending {
                    node_id: node_id.to_owned(),
                    link_id: 1,
                    reply,
                    chunks: None,
                    heard: tokio::time::Instant::now(),
                },
            );
        }
        assert_eq!(state.requests_on("a"), 2);
        assert_eq!(state.requests_on("b"), 1);
        assert_eq!(state.requests_on("c"), 0);
        assert_eq!(state.streams_on("a"), 0);
    }
    fn link_registry(
        id: u64,
    ) -> (
        NodeRegistry,
        Arc<Link>,
        tokio::sync::mpsc::UnboundedReceiver<crate::ws::Outgoing>,
    ) {
        let registry = NodeRegistry::default();
        let (outbox, receiver) = Outbox::detached();
        let link = Arc::new(Link { id, outbox });
        registry.lock().connections.insert(
            "node".into(),
            Connection {
                link: link.clone(),
                node: ConnectedNode {
                    updater: None,
                    host: None,
                    id: "node".into(),
                    role: NodeRole::Node,
                    modes: vec![],
                    workspaces: vec![],
                    connected_at: 0,
                    last_seen_at: 0,
                    added: HashMap::new(),
                },
            },
        );
        (registry, link, receiver)
    }
    fn request(payload: Option<Value>) -> NodeHttpRequest {
        NodeHttpRequest {
            method: pirc_protocol::HttpMethod::Post,
            url: "/x".into(),
            user: "alice".into(),
            payload,
            body_base64: None,
            content_type: None,
        }
    }

    #[tokio::test]
    async fn a_request_that_fails_before_it_is_queued_is_typed_as_not_sent() {
        // No connection at all.
        let none = NodeRegistry::default();
        let error = none.request("node", request(None)).await.unwrap_err();
        assert_eq!(error.code, "node_offline");
        assert!(error.is_not_sent());

        // The connection the caller checked was replaced.
        let (registry, link, mut receiver) = link_registry(7);
        let error = registry
            .request_on("node", NodeConnection(6), request(None))
            .await
            .unwrap_err();
        assert_eq!(error.code, "node_connection_changed");
        assert!(error.is_not_sent());

        // Too large for one frame.
        let big = request(Some(json!("x".repeat(NODE_FRAME_MAX_BYTES))));
        let error = registry.request("node", big).await.unwrap_err();
        assert_eq!(error.code, "payload_too_large");
        assert!(error.is_not_sent());

        // A congested link shares its error code with other failures: the
        // classification is carried by type, not by this string.
        link.outbox.pretend_buffered(NODE_SEND_BUFFER_MAX_BYTES);
        let error = registry.request("node", request(None)).await.unwrap_err();
        assert_eq!(error.code, "node_error");
        assert!(error.is_not_sent());
        assert!(
            !too_many_streams().is_not_sent(),
            "same code, different cause"
        );

        // A link that is already closing.
        let (registry, link, mut closed_receiver) = link_registry(8);
        link.outbox.close(1000, "bye");
        let error = registry.request("node", request(None)).await.unwrap_err();
        assert!(error.is_not_sent());

        // Nothing was queued, and no request was left registered.
        assert!(receiver.try_recv().is_err());
        assert!(matches!(
            closed_receiver.try_recv(),
            Ok(crate::ws::Outgoing::Close(..))
        ));
        assert!(closed_receiver.try_recv().is_err());
        assert!(registry.lock().requests.is_empty());
    }

    #[tokio::test]
    async fn a_request_that_was_queued_and_then_lost_is_not_typed_as_not_sent() {
        let (registry, _link, mut receiver) = link_registry(3);
        let registry = Arc::new(registry);
        let waiting = {
            let registry = registry.clone();
            tokio::spawn(async move { registry.request("node", request(None)).await })
        };
        // The frame is in the queue and the request registered.
        let frame = loop {
            if let Ok(frame) = receiver.try_recv() {
                break frame;
            }
            tokio::task::yield_now().await;
        };
        assert!(matches!(frame, crate::ws::Outgoing::Text(_)));
        assert_eq!(registry.lock().requests.len(), 1);
        // The link drops while the request is pending: the outcome is unknown.
        registry.fail_node("node");
        let error = waiting.await.unwrap().unwrap_err();
        assert_eq!(error.code, "node_offline");
        assert!(!error.is_not_sent());
        assert!(registry.lock().requests.is_empty());
    }

    #[test]
    fn mirror_quota_hint_is_optional_and_only_identifies_the_rejected_endpoint() {
        let legacy = json!({"type":"memory_mirror_ack","ledgerKey":"key","watermark":10});
        assert_eq!(mirror_ack("key", 0, 10, Ok(10)), legacy);
        let ack: pirc_protocol::GatewayMessage = serde_json::from_value(legacy.clone()).unwrap();
        assert_eq!(serde_json::to_value(ack).unwrap(), legacy);
        let ordinary = mirror_ack("key", 10, 20, Err(ApiError::invalid_input()));
        assert!(ordinary.get("rejectedEnd").is_none());
        let quota = mirror_ack(
            "key",
            10,
            20,
            Err(ApiError::new(413, "memory_mirror_quota_exceeded", "quota")),
        );
        assert_eq!(quota["watermark"], 10);
        assert_eq!(quota["rejectedEnd"], 20);
        let decoded: pirc_protocol::GatewayMessage = serde_json::from_value(quota.clone()).unwrap();
        assert_eq!(serde_json::to_value(decoded).unwrap(), quota);
    }

    /// A page's frame: the Node's limits, and a question that stays one
    /// short line (plans/security.md, Step 3b).
    #[test]
    fn reader_frames_are_held_to_the_page_limits() {
        use pirc_protocol::reader::{
            READER_LINK_MAX_CHARS, READER_PAGE_LINKS_MAX, READER_TEXT_MAX_CHARS,
            WEB_READ_QUESTION_MAX,
        };
        let start = |edit: &dyn Fn(&mut Value)| {
            let mut frame = json!({ "type": "reader_start", "requestId": "r", "session": "s",
                "url": "https://example.com/a", "finalUrl": "https://example.com/b",
                "title": "T", "text": "Hello", "links": ["https://example.com/c"],
                "question": "What is the date?" });
            edit(&mut frame);
            within_limits(&serde_json::from_value::<NodeMessage>(frame).unwrap())
        };
        assert!(start(&|_| {}));
        assert!(start(&|f| {
            f.as_object_mut().unwrap().remove("question");
        }));
        assert!(start(&|f| f["text"] = json!("x".repeat(
            READER_TEXT_MAX_CHARS + crate::reader::READER_TEXT_NOTE_MAX_CHARS
        ))));
        assert!(start(
            &|f| f["question"] = json!("q".repeat(WEB_READ_QUESTION_MAX))
        ));
        let too_long = |n: usize| json!("x".repeat(n));
        let invalid: [(&str, Value); 11] = [
            ("requestId", json!("")),
            ("session", too_long(201)),
            ("url", json!("")),
            ("url", too_long(READER_LINK_MAX_CHARS + 1)),
            ("finalUrl", too_long(READER_LINK_MAX_CHARS + 1)),
            ("title", too_long(crate::reader::READER_TITLE_MAX_CHARS + 1)),
            (
                "text",
                too_long(READER_TEXT_MAX_CHARS + crate::reader::READER_TEXT_NOTE_MAX_CHARS + 1),
            ),
            (
                "links",
                json!(vec!["https://a.example/"; READER_PAGE_LINKS_MAX + 1]),
            ),
            ("links", json!([too_long(READER_LINK_MAX_CHARS + 1)])),
            ("question", too_long(WEB_READ_QUESTION_MAX + 1)),
            ("question", json!("one\ntwo")),
        ];
        for (field, value) in invalid {
            assert!(!start(&|f| f[field] = value.clone()), "{field}");
        }
        assert!(!start(&|f| f["question"] = json!(" ")));
        let cancel = |id: &str| {
            within_limits(&NodeMessage::ReaderCancel {
                request_id: id.to_owned(),
            })
        };
        assert!(cancel("r"));
        assert!(cancel(&"r".repeat(100)));
        assert!(!cancel(""));
        assert!(!cancel(&"r".repeat(101)));
    }

    /// A `reader_end` that cannot be queued closes the link, as inference
    /// does, so the node's read fails at once; one that is queued does not.
    #[test]
    fn a_reader_end_that_cannot_be_sent_closes_the_link() {
        let (outbox, mut receiver) = Outbox::detached();
        let link = Link { id: 1, outbox };
        send_reader_end(&link, "r", Ok(pirc_protocol::ReaderDigest::default()));
        assert!(link.outbox.is_open());
        assert!(matches!(
            receiver.try_recv(),
            Ok(crate::ws::Outgoing::Text(text)) if text.contains("reader_end")
        ));
        link.outbox.pretend_buffered(NODE_SEND_BUFFER_MAX_BYTES);
        send_reader_end(&link, "r", Ok(pirc_protocol::ReaderDigest::default()));
        assert!(!link.outbox.is_open());
        assert!(matches!(
            receiver.try_recv(),
            Ok(crate::ws::Outgoing::Close(1013, _))
        ));
    }

    /// Inference cancel and link loss stop their tasks through the stop
    /// signal instead of aborting them, so charges settle; other nodes stay
    /// untouched.
    #[tokio::test]
    async fn cancel_and_link_loss_stop_only_that_nodes_running_work() {
        let registry = NodeRegistry::default();
        let mut stops = Vec::new();
        for (node, id) in [("a", "i1"), ("a", "i2"), ("b", "i1")] {
            let (stop, stopped) = tokio::sync::watch::channel(false);
            registry.lock().inferences.insert(
                (node.to_owned(), id.to_owned()),
                Running {
                    node_id: node.to_owned(),
                    stop,
                },
            );
            stops.push((format!("i:{node}:{id}"), stopped));
        }
        for (node, id) in [("a", "r1"), ("b", "r1")] {
            let (stop, stopped) = tokio::sync::watch::channel(false);
            registry.lock().readers.insert(
                (node.to_owned(), id.to_owned()),
                RunningRead {
                    node_id: node.to_owned(),
                    stop,
                    claimed: false,
                },
            );
            stops.push((format!("r:{node}:{id}"), stopped));
        }
        registry.cancel_inference("a", "i1");
        registry.fail_node("a");
        let state = registry.lock();
        let mut left: Vec<_> = state
            .inferences
            .keys()
            .map(|(node, id)| format!("i:{node}:{id}"))
            .chain(
                state
                    .readers
                    .keys()
                    .map(|(node, id)| format!("r:{node}:{id}")),
            )
            .collect();
        left.sort();
        assert_eq!(left, ["i:b:i1", "r:b:r1"]);
        drop(state);
        let stopped: Vec<bool> = stops.iter().map(|(_, stop)| *stop.borrow()).collect();
        assert_eq!(stopped, [true, true, false, true, false]);
    }

    /// Deltas from a cancelled or replaced run are dropped, including after
    /// the same key has been reused by a new request.
    #[test]
    fn deltas_from_a_stale_or_cancelled_run_are_not_queued() {
        let registry = NodeRegistry::default();
        let key = ("node".to_owned(), "same".to_owned());
        let (old_stop, _old_rx) = tokio::sync::watch::channel(false);
        let (new_stop, new_rx) = tokio::sync::watch::channel(false);
        let (outbox, mut receiver) = Outbox::detached();
        let link = Link { id: 1, outbox };
        registry.lock().inferences.insert(
            key.clone(),
            Running {
                node_id: "node".to_owned(),
                stop: new_stop.clone(),
            },
        );
        assert_eq!(
            registry.send_inference_delta(&key, &old_stop, &link, "stale".to_owned()),
            None
        );
        assert!(receiver.try_recv().is_err());
        assert_eq!(
            registry.send_inference_delta(&key, &new_stop, &link, "live".to_owned()),
            Some(true)
        );
        assert!(matches!(
            receiver.try_recv(),
            Ok(crate::ws::Outgoing::Text(text)) if text == "live"
        ));
        registry.cancel_inference("node", "same");
        assert!(registry.lock().inferences.is_empty());
        assert!(*new_rx.borrow(), "cancellation sets the run's watch flag");
        assert_eq!(
            registry.send_inference_delta(&key, &new_stop, &link, "cancelled".to_owned()),
            None
        );
        assert!(receiver.try_recv().is_err());
    }

    /// An old inference task that was cancelled or lost its link must not
    /// remove or answer a new request with the same key.
    #[test]
    fn a_stale_inference_finish_never_removes_or_answers_a_same_key_replacement() {
        let registry = NodeRegistry::default();
        let key = ("node".to_owned(), "same".to_owned());
        let (old_stop, _old_rx) = tokio::sync::watch::channel(false);
        let (new_stop, _new_rx) = tokio::sync::watch::channel(false);
        registry.lock().inferences.insert(
            key.clone(),
            Running {
                node_id: "node".to_owned(),
                stop: new_stop.clone(),
            },
        );
        let (outbox, mut receiver) = Outbox::detached();
        let link = Link { id: 1, outbox };
        registry.finish_inference(&key, &old_stop, &link, model_error("timeout"));
        assert!(registry.lock().inferences.contains_key(&key));
        assert!(
            receiver.try_recv().is_err(),
            "the stale task queued an event for the replacement"
        );
        old_stop.send_replace(true);
        assert!(*old_stop.borrow(), "the old run is marked cancelled");

        registry.finish_inference(&key, &new_stop, &link, model_error("limit_exceeded"));
        assert!(!registry.lock().inferences.contains_key(&key));
        let frame = match receiver.try_recv() {
            Ok(crate::ws::Outgoing::Text(text)) => text,
            _ => panic!("the current run did not answer"),
        };
        assert!(frame.contains("\"code\":\"limit_exceeded\""), "{frame}");
        registry.finish_inference(&key, &new_stop, &link, model_error("timeout"));
        assert!(receiver.try_recv().is_err());
    }

    /// An old reader task must not claim, remove or answer a same-key
    /// replacement, and a claimed read ignores a later cancel.
    #[test]
    fn a_stale_reader_finish_never_removes_or_answers_a_same_key_replacement() {
        let registry = NodeRegistry::default();
        let key = ("node".to_owned(), "same".to_owned());
        let (old_stop, _old_rx) = tokio::sync::watch::channel(false);
        let (new_stop, _new_rx) = tokio::sync::watch::channel(false);
        registry.lock().readers.insert(
            key.clone(),
            RunningRead {
                node_id: "node".to_owned(),
                stop: new_stop.clone(),
                claimed: false,
            },
        );
        let (outbox, mut receiver) = Outbox::detached();
        let link = Link { id: 1, outbox };
        assert!(!registry.claim_reader(&key, &old_stop));
        registry.finish_reader(
            &key,
            &old_stop,
            false,
            &link,
            Ok(pirc_protocol::ReaderDigest::default()),
        );
        assert!(registry.lock().readers.contains_key(&key));
        assert!(
            receiver.try_recv().is_err(),
            "the stale task queued an answer for the replacement"
        );

        assert!(registry.claim_reader(&key, &new_stop));
        registry.cancel_reader("node", "same");
        assert!(!*new_stop.borrow(), "a claimed read is not cancelled");
        registry.finish_reader(
            &key,
            &new_stop,
            true,
            &link,
            Ok(pirc_protocol::ReaderDigest::default()),
        );
        assert!(!registry.lock().readers.contains_key(&key));
        let frame = match receiver.try_recv() {
            Ok(crate::ws::Outgoing::Text(text)) => text,
            _ => panic!("the current read did not answer"),
        };
        let frame: Value = serde_json::from_str(&frame).unwrap();
        assert_eq!(frame["type"], "reader_end");
        assert_eq!(frame["requestId"], "same");
        assert!(frame["result"].get("ok").is_some(), "{frame}");
        registry.finish_reader(
            &key,
            &new_stop,
            true,
            &link,
            Ok(pirc_protocol::ReaderDigest::default()),
        );
        assert!(receiver.try_recv().is_err());
    }

    #[test]
    fn an_empty_failed_or_aborted_final_uses_the_previous_report_once() {
        let observed = ObservedUsage(Mutex::new(None));
        let previous = Usage {
            input: 1000,
            output: 1,
            cache_read: 4000,
            cache_write: 200,
            cache_write_1h: 0,
            total_tokens: 5201,
        };
        let message = |stop: pirc_protocol::StopReason, usage: Usage| AssistantMessage {
            content: Vec::new(),
            api: "anthropic-messages".to_owned(),
            provider: "p".to_owned(),
            model: "m".to_owned(),
            usage,
            stop_reason: stop,
            error_message: None,
            timestamp: 1,
            completed_at: None,
            canonical_provider: None,
            response_id: None,
            response_model: None,
        };
        let empty = Usage {
            input: 0,
            output: 0,
            cache_read: 0,
            cache_write: 0,
            cache_write_1h: 0,
            total_tokens: 0,
        };
        for stop in [
            pirc_protocol::StopReason::Error,
            pirc_protocol::StopReason::Aborted,
        ] {
            observed.set(&previous);
            let message = message(stop, empty.clone());
            assert_eq!(carried_usage(&message, &observed), Some(previous.clone()));
            assert_eq!(carried_usage(&message, &observed), None, "used only once");
        }
        // A valid final usage is kept as is and leaves the earlier report.
        observed.set(&previous);
        let valid = message(pirc_protocol::StopReason::Aborted, previous.clone());
        assert_eq!(carried_usage(&valid, &observed), None);
        assert_eq!(observed.take(), Some(previous.clone()));
        // A normal stop with no usage is not an aborted/error final.
        observed.set(&previous);
        let normal = message(pirc_protocol::StopReason::Stop, empty);
        assert_eq!(carried_usage(&normal, &observed), None);
        assert_eq!(observed.take(), Some(previous));
    }

    #[test]
    fn observed_usage_keeps_a_report_against_an_empty_partial() {
        let observed = ObservedUsage(Mutex::new(None));
        let reported = Usage {
            input: 1000,
            output: 1,
            cache_read: 4000,
            cache_write: 200,
            cache_write_1h: 0,
            total_tokens: 5201,
        };
        observed.set(&reported);
        observed.set(&Usage {
            input: 0,
            output: 0,
            cache_read: 0,
            cache_write: 0,
            cache_write_1h: 0,
            total_tokens: 0,
        });
        assert_eq!(observed.take(), Some(reported));
        assert_eq!(observed.take(), None);
    }

    /// A node's `reader_cancel` stops its own read through the read's stop
    /// signal, without aborting it (so that it settles its charge); a read
    /// it does not know of, or another node's, is left alone.
    #[tokio::test]
    async fn a_reader_cancel_stops_only_that_read() {
        let registry = NodeRegistry::default();
        let mut stops = Vec::new();
        for (node, id) in [("a", "r1"), ("a", "r2"), ("b", "r1")] {
            let (stop, stopped) = tokio::sync::watch::channel(false);
            let task = tokio::spawn(std::future::pending::<()>());
            registry.lock().readers.insert(
                (node.to_owned(), id.to_owned()),
                RunningRead {
                    node_id: node.to_owned(),
                    stop,
                    claimed: false,
                },
            );
            stops.push((stopped, task));
        }
        registry.cancel_reader("a", "unknown");
        registry.cancel_reader("a", "r1");
        let state = registry.lock();
        let mut left: Vec<_> = state.readers.keys().cloned().collect();
        left.sort();
        assert_eq!(
            left,
            [
                ("a".to_owned(), "r2".to_owned()),
                ("b".to_owned(), "r1".to_owned())
            ]
        );
        drop(state);
        let stopped: Vec<bool> = stops.iter().map(|(stop, _)| *stop.borrow()).collect();
        assert_eq!(stopped, [true, false, false]);
        assert!(stops.iter().all(|(_, task)| !task.is_finished()));
    }

    fn pending_chunked_response(
        registry: &NodeRegistry,
        request_id: &str,
        node_id: &str,
        link_id: u64,
        chunked: bool,
    ) -> oneshot::Receiver<ApiResult<NodeHttpResponse>> {
        let (reply, answer) = oneshot::channel();
        registry.lock().requests.insert(
            request_id.to_owned(),
            Pending {
                node_id: node_id.to_owned(),
                link_id,
                reply,
                chunks: chunked.then_some(ChunkTarget::Empty),
                heard: tokio::time::Instant::now(),
            },
        );
        answer
    }

    fn chunk_bytes_used(registry: &NodeRegistry, node_id: &str) -> usize {
        registry
            .chunk_budgets
            .lock()
            .unwrap()
            .get(node_id)
            .map_or(0, |bytes| bytes.load(Ordering::Acquire))
    }

    fn chunk_part(
        _request_id: &str,
        index: u32,
        count: u32,
        total_bytes: u64,
        data: &[u8],
    ) -> NodeHttpResponse {
        let part = SnapshotChunkPart {
            index,
            count,
            total_bytes,
            data_base64: STANDARD.encode(data),
        };
        let mut body = serde_json::Map::new();
        body.insert(
            SNAPSHOT_CHUNK_FIELD.to_owned(),
            serde_json::to_value(part).unwrap(),
        );
        NodeHttpResponse {
            status: 200,
            body: Some(Value::Object(body)),
        }
    }

    #[tokio::test]
    async fn chunked_snapshots_reassemble_and_non_opted_responses_stay_whole() {
        let registry = Arc::new(NodeRegistry::default());
        let original = NodeHttpResponse {
            status: 200,
            body: Some(json!({
                "session": {"id": "s"},
                "history": [{"text": "hello"}, {"text": "world"}],
            })),
        };
        let bytes = serde_json::to_vec(&original).unwrap();
        let mut answer = pending_chunked_response(&registry, "chunks", "node", 1, true);
        let half = bytes.len() / 2;
        let first = chunk_part("chunks", 0, 2, bytes.len() as u64, &bytes[..half]);
        // Another node and another connection cannot feed this request.
        receive_response(&registry, "other", 1, "chunks".into(), first.clone());
        receive_response(&registry, "node", 2, "chunks".into(), first.clone());
        assert!(answer.try_recv().is_err());
        receive_response(&registry, "node", 1, "chunks".into(), first);
        receive_response(
            &registry,
            "node",
            1,
            "chunks".into(),
            chunk_part("chunks", 1, 2, bytes.len() as u64, &bytes[half..]),
        );
        assert_eq!(answer.await.unwrap().unwrap(), original);
        assert!(registry.lock().requests.is_empty());

        // A small answer on an opted-in request (or an old Node) is final.
        let small = NodeHttpResponse {
            status: 200,
            body: Some(json!({"ok": true})),
        };
        let answer = pending_chunked_response(&registry, "small", "node", 1, true);
        receive_response(&registry, "node", 1, "small".into(), small.clone());
        assert_eq!(answer.await.unwrap().unwrap(), small);

        // A non-opted request never interprets the chunk marker.
        let marked = chunk_part("plain", 0, 1, 1, b"x");
        let answer = pending_chunked_response(&registry, "plain", "node", 1, false);
        receive_response(&registry, "node", 1, "plain".into(), marked.clone());
        assert_eq!(answer.await.unwrap().unwrap(), marked);
    }

    #[tokio::test]
    async fn malformed_or_interrupted_chunks_fail_only_their_request() {
        let registry = Arc::new(NodeRegistry::default());
        let bytes = serde_json::to_vec(&NodeHttpResponse {
            status: 200,
            body: Some(json!({"ok": true})),
        })
        .unwrap();
        let half = bytes.len() / 2;

        let healthy = pending_chunked_response(&registry, "healthy", "node", 1, true);
        let marked = |marker: Value| {
            let mut body = serde_json::Map::new();
            body.insert(SNAPSHOT_CHUNK_FIELD.to_owned(), marker);
            NodeHttpResponse {
                status: 200,
                body: Some(Value::Object(body)),
            }
        };
        let cases: [(&str, NodeHttpResponse); 5] = [
            ("schema", marked(json!({"index": 0}))),
            (
                "bad-base64",
                marked(json!({
                    "index": 0, "count": 1, "totalBytes": 4, "dataBase64": "!!!!"
                })),
            ),
            (
                "too-large",
                chunk_part("too-large", 0, 1, SNAPSHOT_CHUNK_MAX_BYTES as u64 + 1, b"x"),
            ),
            (
                "out-of-sequence",
                chunk_part("out-of-sequence", 1, 2, bytes.len() as u64, &bytes[half..]),
            ),
            ("invalid-json", chunk_part("invalid-json", 0, 1, 1, b"x")),
        ];
        for (id, data) in cases {
            let answer = pending_chunked_response(&registry, id, "node", 1, true);
            receive_response(&registry, "node", 1, id.into(), data);
            let error = answer.await.unwrap().unwrap_err();
            assert_eq!((error.status, error.code), (502, "node_error"), "{id}");
        }

        // A normal answer after a partial chunk is malformed, not a fresh final.
        let answer = pending_chunked_response(&registry, "interleaved", "node", 1, true);
        receive_response(
            &registry,
            "node",
            1,
            "interleaved".into(),
            chunk_part("interleaved", 0, 2, bytes.len() as u64, &bytes[..half]),
        );
        receive_response(
            &registry,
            "node",
            1,
            "interleaved".into(),
            NodeHttpResponse {
                status: 200,
                body: Some(json!({"ok": true})),
            },
        );
        let error = answer.await.unwrap().unwrap_err();
        assert_eq!((error.status, error.code), (502, "node_error"));

        // The unrelated opted-in request still completes.
        receive_response(
            &registry,
            "node",
            1,
            "healthy".into(),
            chunk_part("healthy", 0, 2, bytes.len() as u64, &bytes[..half]),
        );
        receive_response(
            &registry,
            "node",
            1,
            "healthy".into(),
            chunk_part("healthy", 1, 2, bytes.len() as u64, &bytes[half..]),
        );
        assert_eq!(healthy.await.unwrap().unwrap().status, 200);
        assert!(registry.lock().requests.is_empty());
    }

    #[tokio::test(start_paused = true)]
    async fn a_drain_just_inside_the_node_limit_has_time_to_reply() {
        let (registry, _link, mut outbox) = link_registry(1);
        let registry = Arc::new(registry);
        let requester = registry.clone();
        let task = tokio::spawn(async move {
            requester
                .request(
                    "node",
                    NodeHttpRequest {
                        method: pirc_protocol::HttpMethod::Post,
                        url: "/api/sessions/s/execution-fences/op/drain".into(),
                        user: "alice".into(),
                        payload: None,
                        body_base64: None,
                        content_type: None,
                    },
                )
                .await
        });
        let Some(crate::ws::Outgoing::Text(text)) = outbox.recv().await else {
            panic!("expected drain request");
        };
        let frame: Value = serde_json::from_str(&text).unwrap();
        // 200 ms in each direction and 29.9 s draining at the Node.
        tokio::time::sleep(Duration::from_millis(30_300)).await;
        receive_response(
            &registry,
            "node",
            1,
            frame["requestId"].as_str().unwrap().to_owned(),
            NodeHttpResponse {
                status: 200,
                body: None,
            },
        );
        assert_eq!(task.await.unwrap().unwrap().status, 200);
    }

    #[tokio::test(start_paused = true)]
    async fn incomplete_chunked_snapshots_time_out_and_drop_their_buffer() {
        let (registry, _link, mut outbox) = link_registry(1);
        let registry = Arc::new(registry);
        let request = || NodeHttpRequest {
            method: pirc_protocol::HttpMethod::Get,
            url: "/api/sessions/s/snapshot?pircChunked=1".into(),
            user: "alice".into(),
            payload: None,
            body_base64: None,
            content_type: None,
        };
        let task = {
            let registry = registry.clone();
            tokio::spawn(async move { registry.request_chunked("node", request()).await })
        };
        let request_id = loop {
            if let Ok(crate::ws::Outgoing::Text(text)) = outbox.try_recv() {
                let frame: Value = serde_json::from_str(&text).unwrap();
                break frame["requestId"].as_str().unwrap().to_owned();
            }
            tokio::task::yield_now().await;
        };
        let bytes = serde_json::to_vec(&NodeHttpResponse {
            status: 200,
            body: Some(json!({"ok": true})),
        })
        .unwrap();
        receive_response(
            &registry,
            "node",
            1,
            request_id.clone(),
            chunk_part(&request_id, 0, 2, bytes.len() as u64, &bytes[..1]),
        );
        assert_eq!(registry.lock().requests.len(), 1);
        tokio::time::advance(REQUEST_TIMEOUT + Duration::from_secs(1)).await;
        let error = task.await.unwrap().unwrap_err();
        assert_eq!(error.code, "node_timeout");
        assert!(registry.lock().requests.is_empty());
        // A late part after the timeout is ignored.
        receive_response(
            &registry,
            "node",
            1,
            request_id,
            chunk_part("late", 1, 2, bytes.len() as u64, &bytes[1..]),
        );
        assert!(registry.lock().requests.is_empty());
    }

    /// 5 MB at 1 Mbit/s takes 40 s: longer than the limit on an answer, which
    /// counts from the last part.
    #[tokio::test(start_paused = true)]
    async fn a_large_snapshot_over_a_slow_link_is_not_timed_out() {
        const BYTES: usize = 5 * 1024 * 1024;
        const PART: usize = 128 * 1024;
        let (registry, _link, mut outbox) = link_registry(1);
        let registry = Arc::new(registry);
        let task = {
            let registry = registry.clone();
            tokio::spawn(async move {
                registry
                    .request_chunked(
                        "node",
                        NodeHttpRequest {
                            method: pirc_protocol::HttpMethod::Get,
                            url: "/api/sessions/s/snapshot?pircChunked=1".into(),
                            user: "alice".into(),
                            payload: None,
                            body_base64: None,
                            content_type: None,
                        },
                    )
                    .await
            })
        };
        let request_id = loop {
            if let Ok(crate::ws::Outgoing::Text(text)) = outbox.try_recv() {
                let frame: Value = serde_json::from_str(&text).unwrap();
                break frame["requestId"].as_str().unwrap().to_owned();
            }
            tokio::task::yield_now().await;
        };
        let original = NodeHttpResponse {
            status: 200,
            body: Some(json!({ "history": "x".repeat(BYTES) })),
        };
        let bytes = serde_json::to_vec(&original).unwrap();
        let count = bytes.len().div_ceil(PART);
        let started = tokio::time::Instant::now();
        for (index, part) in bytes.chunks(PART).enumerate() {
            // What a part takes at 125,000 bytes a second.
            tokio::time::sleep(Duration::from_secs_f64(part.len() as f64 / 125_000.0)).await;
            receive_response(
                &registry,
                "node",
                1,
                request_id.clone(),
                chunk_part(
                    &request_id,
                    index as u32,
                    count as u32,
                    bytes.len() as u64,
                    part,
                ),
            );
        }
        assert!(started.elapsed() > REQUEST_TIMEOUT);
        assert_eq!(task.await.unwrap().unwrap(), original);
    }

    #[tokio::test]
    async fn cancelling_a_chunked_snapshot_drops_its_partial_buffer() {
        let (registry, _link, mut outbox) = link_registry(1);
        let registry = Arc::new(registry);
        let task = {
            let registry = registry.clone();
            tokio::spawn(async move {
                registry
                    .request_chunked(
                        "node",
                        NodeHttpRequest {
                            method: pirc_protocol::HttpMethod::Get,
                            url: "/api/sessions/s/snapshot?pircChunked=1".into(),
                            user: "alice".into(),
                            payload: None,
                            body_base64: None,
                            content_type: None,
                        },
                    )
                    .await
            })
        };
        let request_id = loop {
            if let Ok(crate::ws::Outgoing::Text(text)) = outbox.try_recv() {
                let frame: Value = serde_json::from_str(&text).unwrap();
                break frame["requestId"].as_str().unwrap().to_owned();
            }
            tokio::task::yield_now().await;
        };
        let bytes = serde_json::to_vec(&NodeHttpResponse {
            status: 200,
            body: Some(json!({"ok": true})),
        })
        .unwrap();
        receive_response(
            &registry,
            "node",
            1,
            request_id.clone(),
            chunk_part(&request_id, 0, 2, bytes.len() as u64, &bytes[..1]),
        );
        assert_eq!(registry.lock().requests.len(), 1);
        // Aborting the future runs the request's Forget guard, which removes
        // the pending entry and its partial bytes.
        task.abort();
        assert!(task.await.unwrap_err().is_cancelled());
        assert!(registry.lock().requests.is_empty());
        receive_response(
            &registry,
            "node",
            1,
            request_id,
            chunk_part("late", 1, 2, bytes.len() as u64, &bytes[1..]),
        );
        assert!(registry.lock().requests.is_empty());
    }

    #[tokio::test]
    async fn a_replaced_connection_fails_and_drops_a_partial_chunked_snapshot() {
        let (app, _dir) = crate::test_support::app_with_models(json!({}));
        let (_first, _) = registered_session(&app, "replace-node", None);
        let answer = pending_chunked_response(&app.nodes, "cut", "replace-node", 1, true);
        let bytes = serde_json::to_vec(&NodeHttpResponse {
            status: 200,
            body: Some(json!({"ok": true})),
        })
        .unwrap();
        receive_response(
            &app.nodes,
            "replace-node",
            1,
            "cut".into(),
            chunk_part("cut", 0, 2, bytes.len() as u64, &bytes[..1]),
        );
        let (outbox, receiver) = Outbox::detached();
        std::mem::forget(receiver);
        let mut replacement = LinkSession {
            app: app.clone(),
            node_id: "replace-node".to_owned(),
            link: Arc::new(Link { id: 2, outbox }),
            registered: false,
            update_only: None,
            ignored: false,
            seen: Arc::new(Mutex::new((Instant::now(), false))),
        };
        replacement.register(json!({ "type": "register", "role": "node",
            "protocol": NODE_PROTOCOL_VERSION, "modes": [], "workspaces": [] }));
        let error = answer.await.unwrap().unwrap_err();
        assert_eq!(error.code, "node_offline");
        assert!(app.nodes.lock().requests.is_empty());
    }

    #[tokio::test]
    async fn chunk_reassembly_budget_is_aggregate_and_small_requests_still_pass() {
        let registry = Arc::new(NodeRegistry::default());
        let max = SNAPSHOT_CHUNK_MAX_BYTES as u64;
        let first = pending_chunked_response(&registry, "first", "node", 1, true);
        receive_response(
            &registry,
            "node",
            1,
            "first".into(),
            chunk_part("first", 0, 2, max, b"x"),
        );
        let mut second = pending_chunked_response(&registry, "second", "node", 1, true);
        receive_response(
            &registry,
            "node",
            1,
            "second".into(),
            chunk_part("second", 0, 2, max, b"x"),
        );
        assert_eq!(chunk_bytes_used(&registry, "node"), 2 * max as usize);

        // A third large reassembly is refused for that request only.
        let third = pending_chunked_response(&registry, "third", "node", 1, true);
        receive_response(
            &registry,
            "node",
            1,
            "third".into(),
            chunk_part("third", 0, 2, max, b"x"),
        );
        let error = third.await.unwrap().unwrap_err();
        assert_eq!((error.status, error.code), (503, "node_error"));
        assert_eq!(chunk_bytes_used(&registry, "node"), 2 * max as usize);

        // Small normal responses, opted in or not, still complete immediately.
        for (id, chunked) in [("plain", false), ("small", true)] {
            let answer = pending_chunked_response(&registry, id, "node", 1, chunked);
            let response = NodeHttpResponse {
                status: 200,
                body: Some(json!({"ok": id})),
            };
            receive_response(&registry, "node", 1, id.into(), response.clone());
            assert_eq!(answer.await.unwrap().unwrap(), response);
        }
        assert_eq!(chunk_bytes_used(&registry, "node"), 2 * max as usize);

        // A malformed continuation drops the first reassembly and frees its budget.
        receive_response(
            &registry,
            "node",
            1,
            "first".into(),
            chunk_part("first", 1, 2, max, b"y"),
        );
        let error = first.await.unwrap().unwrap_err();
        assert_eq!((error.status, error.code), (502, "node_error"));
        assert_eq!(chunk_bytes_used(&registry, "node"), max as usize);

        let mut later = pending_chunked_response(&registry, "later", "node", 1, true);
        receive_response(
            &registry,
            "node",
            1,
            "later".into(),
            chunk_part("later", 0, 2, max, b"z"),
        );
        assert!(later.try_recv().is_err());
        assert_eq!(chunk_bytes_used(&registry, "node"), 2 * max as usize);
        // The second reassembly is still waiting, not failed by the others.
        assert!(second.try_recv().is_err());
    }

    #[tokio::test(flavor = "current_thread")]
    async fn chunk_headers_are_checked_before_queueing_without_a_worker() {
        let registry = Arc::new(NodeRegistry::default());
        for (id, part) in [
            ("first-empty", chunk_part("first-empty", 0, 1, 1, b"")),
            ("first-index", chunk_part("first-index", 1, 2, 4, b"ab")),
            (
                "too-many-parts",
                chunk_part(
                    "too-many-parts",
                    0,
                    SNAPSHOT_CHUNK_MAX_PARTS as u32 + 1,
                    SNAPSHOT_CHUNK_MAX_PARTS as u64 + 1,
                    b"x",
                ),
            ),
        ] {
            let mut answer = pending_chunked_response(&registry, id, "node", 1, true);
            receive_response(&registry, "node", 1, id.into(), part);
            let error = answer.try_recv().unwrap().unwrap_err();
            assert_eq!((error.status, error.code), (502, "node_error"), "{id}");
            assert_eq!(chunk_bytes_used(&registry, "node"), 0, "{id}");
        }

        let second_cases: [(&str, NodeHttpResponse, NodeHttpResponse); 5] = [
            (
                "empty",
                chunk_part("empty", 0, 2, 4, b"ab"),
                chunk_part("empty", 1, 2, 4, b""),
            ),
            (
                "wrong-index",
                chunk_part("wrong-index", 0, 3, 6, b"ab"),
                chunk_part("wrong-index", 2, 3, 6, b"cd"),
            ),
            (
                "changed-count",
                chunk_part("changed-count", 0, 2, 4, b"ab"),
                chunk_part("changed-count", 1, 3, 6, b"cd"),
            ),
            (
                "changed-total",
                chunk_part("changed-total", 0, 2, 4, b"ab"),
                chunk_part("changed-total", 1, 2, 5, b"cd"),
            ),
            (
                "repeated",
                chunk_part("repeated", 0, 1, 2, b"ab"),
                chunk_part("repeated", 0, 1, 2, b"x"),
            ),
        ];
        for (id, first_part, bad_part) in second_cases {
            let mut answer = pending_chunked_response(&registry, id, "node", 1, true);
            receive_response(&registry, "node", 1, id.into(), first_part);
            assert!(answer.try_recv().is_err(), "{id}");
            receive_response(&registry, "node", 1, id.into(), bad_part);
            let error = answer.try_recv().unwrap().unwrap_err();
            assert_eq!((error.status, error.code), (502, "node_error"), "{id}");
            // The scheduled worker has not run; once it does, the budget frees.
            assert!(chunk_bytes_used(&registry, "node") > 0, "{id}");
            for _ in 0..4 {
                tokio::task::yield_now().await;
            }
            assert_eq!(chunk_bytes_used(&registry, "node"), 0, "{id}");
        }

        // A bounded part queue refuses synchronously when it is already full.
        let (parts, mut rx) = mpsc::channel(1);
        let (reply, mut answer) = oneshot::channel();
        registry.lock().requests.insert(
            "bounded".into(),
            Pending {
                node_id: "node".into(),
                link_id: 1,
                reply,
                chunks: Some(ChunkTarget::Active {
                    parts,
                    count: 2,
                    total_bytes: 4,
                    next: 0,
                    queued_base64: 0,
                    max_base64: snapshot_base64_limit(4),
                }),
                heard: tokio::time::Instant::now(),
            },
        );
        receive_response(
            &registry,
            "node",
            1,
            "bounded".into(),
            chunk_part("bounded", 0, 2, 4, b"ab"),
        );
        assert!(answer.try_recv().is_err());
        receive_response(
            &registry,
            "node",
            1,
            "bounded".into(),
            chunk_part("bounded", 1, 2, 4, b"cd"),
        );
        let error = answer.try_recv().unwrap().unwrap_err();
        assert_eq!((error.status, error.code), (502, "node_error"));
        assert_eq!(rx.try_recv().unwrap().index, 0);
        assert!(registry.lock().requests.is_empty());
    }

    fn detached_link_session(
        app: &AppState,
        node_id: &str,
    ) -> (
        LinkSession,
        tokio::sync::mpsc::UnboundedReceiver<crate::ws::Outgoing>,
    ) {
        let (outbox, receiver) = Outbox::detached();
        let session = LinkSession {
            app: app.clone(),
            node_id: node_id.to_owned(),
            link: Arc::new(Link { id: 1, outbox }),
            registered: false,
            update_only: None,
            ignored: false,
            seen: Arc::new(Mutex::new((Instant::now(), false))),
        };
        (session, receiver)
    }

    fn registration_frame(workspaces: Vec<Value>) -> Value {
        json!({
            "type": "register",
            "role": "node",
            "protocol": NODE_PROTOCOL_VERSION,
            "modes": ["directory"],
            "workspaces": workspaces,
        })
    }

    fn workspace_frame(index: usize, roles: Option<Vec<Value>>) -> Value {
        let mut workspace = json!({
            "id": format!("ws-{index:03}"),
            "displayName": format!("Workspace {index}"),
            "mode": "directory",
        });
        if let Some(roles) = roles {
            workspace["roles"] = Value::Array(roles);
        }
        workspace
    }

    fn roles_frames(count: usize) -> Vec<Value> {
        (0..count)
            .map(|index| {
                json!({
                    "name": format!("role-{index:03}"),
                    "description": format!("Role {index}"),
                    "source": "workspace",
                })
            })
            .collect()
    }

    fn drain_registration(
        receiver: &mut tokio::sync::mpsc::UnboundedReceiver<crate::ws::Outgoing>,
    ) -> (Vec<Value>, Option<(u16, String)>) {
        let (mut frames, mut closed) = (Vec::new(), None);
        while let Ok(outgoing) = receiver.try_recv() {
            match outgoing {
                crate::ws::Outgoing::Text(text) => {
                    frames.push(serde_json::from_str(&text).unwrap())
                }
                crate::ws::Outgoing::Close(code, reason) => closed = Some((code, reason)),
            }
        }
        (frames, closed)
    }

    #[tokio::test]
    async fn registration_limits_accept_exact_bounds_and_explain_excess() {
        let (app, _dir) = crate::test_support::app_with_models(json!({}));
        let exact = registration_frame(
            (0..200)
                .map(|index| workspace_frame(index, (index == 0).then(|| roles_frames(100))))
                .collect(),
        );
        let (mut session, mut receiver) = detached_link_session(&app, "node-exact");
        session.register(exact);
        assert!(session.registered);
        assert!(drain_registration(&mut receiver).1.is_none());

        let over_workspaces =
            registration_frame((0..201).map(|index| workspace_frame(index, None)).collect());
        let (mut session, mut receiver) = detached_link_session(&app, "node-over-workspaces");
        session.register(over_workspaces);
        assert!(!session.registered);
        let (frames, closed) = drain_registration(&mut receiver);
        let error = frames
            .iter()
            .find(|frame| frame["type"] == "registration_error")
            .unwrap_or_else(|| panic!("no registration_error frame: {frames:?}"));
        assert_eq!(error["status"], 409);
        assert_eq!(error["code"], "workspace_limit");
        let message = error["message"].as_str().unwrap();
        for needle in ["201", "200", "workspace", "archive"] {
            assert!(
                message.contains(needle),
                "{needle:?} missing from {message:?}"
            );
        }
        let (code, reason) = closed.expect("a close frame");
        assert_eq!(code, 1008);
        for needle in ["200", "archive", "workspace"] {
            assert!(
                reason.contains(needle),
                "{needle:?} missing from {reason:?}"
            );
        }

        let over_roles = registration_frame(vec![workspace_frame(0, Some(roles_frames(101)))]);
        let (mut session, mut receiver) = detached_link_session(&app, "node-over-roles");
        session.register(over_roles);
        assert!(!session.registered);
        let (frames, closed) = drain_registration(&mut receiver);
        let error = frames
            .iter()
            .find(|frame| frame["type"] == "registration_error")
            .unwrap_or_else(|| panic!("no registration_error frame: {frames:?}"));
        assert_eq!(error["status"], 409);
        assert_eq!(error["code"], "role_limit");
        let message = error["message"].as_str().unwrap();
        for needle in ["101", "100", "role", "remove", "ws-000"] {
            assert!(
                message.contains(needle),
                "{needle:?} missing from {message:?}"
            );
        }
        let (code, reason) = closed.expect("a close frame");
        assert_eq!(code, 1008);
        for needle in ["100", "remove", "role"] {
            assert!(
                reason.contains(needle),
                "{needle:?} missing from {reason:?}"
            );
        }
    }

    /// Every workspace a node may register, each with every role it may have,
    /// as a node's roles are usually written, still goes in one frame.
    #[tokio::test]
    async fn a_registration_at_both_limits_fits_one_frame() {
        let roles: Vec<Value> = (0..100)
            .map(|index| {
                json!({
                    "name": format!("release-reviewer-{index:03}"),
                    "description": "d".repeat(200),
                    "models": ["anthropic/claude-sonnet-latest", "openai/gpt-latest-codex"],
                    "thinking": "medium",
                    "tools": ["read", "write", "edit", "bash", "grep", "find", "ls", "web_fetch"],
                    "source": "workspace",
                    "overrides": "builtin",
                })
            })
            .collect();
        let text = registration_frame(
            (0..200)
                .map(|index| workspace_frame(index, Some(roles.clone())))
                .collect(),
        )
        .to_string();
        assert!(text.len() <= NODE_FRAME_MAX_BYTES, "{} bytes", text.len());
        let (app, _dir) = crate::test_support::app_with_models(json!({}));
        let (mut session, mut receiver) = detached_link_session(&app, "node-full");
        session.handle(Received::Text(text));
        assert!(session.registered);
        assert!(drain_registration(&mut receiver).1.is_none());
    }
}
