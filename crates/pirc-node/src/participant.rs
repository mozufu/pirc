//! The socket an update participant talks to this node through (P48, P69).
//!
//! The participant is the updater on this node host. It connects to a Unix
//! socket that only this node's user (and root) can reach, and exchanges
//! JSON lines with the node: it writes `updater` messages, the node writes
//! back `updater` messages and `updater_refused` notices
//! ([`pirc_protocol::updater`]). The node does not read the `body`; it
//! checks the outer layer (version, names, [`ENVELOPE_MAX_BYTES`]) and
//! relays the message over its link to the Gateway, which hands it to the
//! coordinator. The link may be an ordinary one or an update-only one: the
//! node protocol of the Gateway does not matter to a participant.
//!
//! One participant is connected at a time; a new connection replaces the
//! older. Nothing is queued beyond a few messages: the participant asks and
//! waits for the answer, so a message that cannot be passed on (no link, a
//! backlog on the link, a participant that stopped reading) is refused or
//! dropped, and the participant asks again. Delivery is at most once, and a
//! message is named by its `id`.
//!
//! The node never listens on a port; this socket is a file in the node's
//! private state directory (or the configured path), mode 0600.

use std::os::unix::fs::{FileTypeExt, PermissionsExt};
use std::path::Path;
use std::sync::{Arc, Mutex, MutexGuard};

use pirc_protocol::updater::{
    ENVELOPE_MAX_BYTES, RefusalCode, SPOKEN_ENVELOPE_VERSIONS, UpdaterEnvelope, refusal_frame,
};
use pirc_protocol::{NodeMessage, SocketPath};
use serde_json::Value;
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::net::{UnixListener, UnixStream};
use tokio::sync::mpsc;
use tokio::task::AbortHandle;

use crate::services::WeakNode;

/// Messages for the participant waiting to be written. The participant
/// asks and waits, so a few are plenty; past this a message is dropped.
const OUTBOUND_MAX: usize = 4;
struct Client {
    id: u64,
    out: mpsc::Sender<String>,
    task: AbortHandle,
}

#[derive(Default)]
struct State {
    client: Option<Client>,
    next: u64,
}

pub struct Participant {
    node: WeakNode,
    state: Mutex<State>,
    accept: Mutex<Option<AbortHandle>>,
}

impl Participant {
    pub fn new(node: WeakNode) -> Self {
        Self {
            node,
            state: Mutex::default(),
            accept: Mutex::new(None),
        }
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        self.state
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    /// Listen on the configured socket. The socket is optional: a node
    /// whose socket cannot be made says so and runs without a participant
    /// (updated by hand).
    pub fn start(self: &Arc<Self>) {
        let Some(node) = self.node.upgrade() else {
            return;
        };
        let Some(path) = node.config.participant_socket.clone() else {
            return;
        };
        drop(node);
        match bind(&path) {
            Ok((listener, _bound)) => {
                let this = self.clone();
                let accepting = tokio::spawn(async move {
                    // The path stays open while the node listens.
                    let _bound = _bound;
                    this.accept(listener).await;
                });
                *self.accept.lock().unwrap_or_else(|p| p.into_inner()) =
                    Some(accepting.abort_handle());
            }
            Err(error) => crate::log::error(&format!(
                "the update participant socket {} cannot be made, so no updater on this host can \
                 update this node: {error}",
                path.display()
            )),
        }
    }

    /// Stop listening and drop the participant; the socket file goes.
    pub fn close(&self) {
        if let Some(accepting) = self.accept.lock().unwrap_or_else(|p| p.into_inner()).take() {
            accepting.abort();
        }
        if let Some(client) = self.lock().client.take() {
            client.task.abort();
        }
        if let Some(path) = self
            .node
            .upgrade()
            .and_then(|node| node.config.participant_socket.clone())
        {
            let _ = std::fs::remove_file(path);
        }
    }

    async fn accept(self: Arc<Self>, listener: UnixListener) {
        loop {
            let stream = match listener.accept().await {
                Ok((stream, _)) => stream,
                Err(error) => {
                    crate::log::warn(&format!("update participant socket: accept: {error}"));
                    tokio::time::sleep(std::time::Duration::from_millis(100)).await;
                    continue;
                }
            };
            // The socket's mode already keeps other users out; the peer is
            // checked too, so a socket whose mode was loosened is no door.
            let allowed = stream
                .peer_cred()
                .is_ok_and(|peer| peer.uid() == nix::unistd::geteuid().as_raw() || peer.uid() == 0);
            if !allowed {
                crate::log::warn("update participant socket: refused a connection of another user");
                continue;
            }
            self.connected(stream);
        }
    }

    fn connected(self: &Arc<Self>, stream: UnixStream) {
        let (out, queue) = mpsc::channel(OUTBOUND_MAX);
        let mut state = self.lock();
        state.next += 1;
        let id = state.next;
        let this = self.clone();
        let task = tokio::spawn(async move {
            this.serve(stream, queue).await;
            let mut state = this.lock();
            if state.client.as_ref().is_some_and(|client| client.id == id) {
                state.client = None;
            }
        })
        .abort_handle();
        if let Some(older) = state.client.replace(Client { id, out, task }) {
            older.task.abort();
        }
    }

    async fn serve(&self, stream: UnixStream, mut queue: mpsc::Receiver<String>) {
        let (read, mut write) = stream.into_split();
        let mut lines = BufReader::new(read);
        // A line being read: kept across the writes the loop does in between.
        let mut line = Vec::new();
        loop {
            tokio::select! {
                outgoing = queue.recv() => {
                    let Some(mut text) = outgoing else { return };
                    text.push('\n');
                    if write.write_all(text.as_bytes()).await.is_err() {
                        return;
                    }
                }
                read = async {
                    let room = (ENVELOPE_MAX_BYTES + 1).saturating_sub(line.len()) as u64;
                    (&mut lines).take(room).read_until(b'\n', &mut line).await
                } => {
                    if read.is_err() || (matches!(read, Ok(0)) && line.len() <= ENVELOPE_MAX_BYTES) {
                        return;
                    }
                    if line.len() > ENVELOPE_MAX_BYTES {
                        // The rest of the line cannot be told apart from a
                        // next message: say so and end the connection.
                        let refusal = refusal_frame(None, RefusalCode::TooLarge).to_string() + "\n";
                        let _ = write.write_all(refusal.as_bytes()).await;
                        return;
                    }
                    if line.last() != Some(&b'\n') {
                        continue;
                    }
                    let answer = self.relay_line(&line);
                    line.clear();
                    if let Some(answer) = answer {
                        let mut text = answer.to_string();
                        text.push('\n');
                        if write.write_all(text.as_bytes()).await.is_err() {
                            return;
                        }
                    }
                }
            }
        }
    }

    /// One line from the participant: relayed over the link, or the refusal
    /// to answer it with.
    fn relay_line(&self, line: &[u8]) -> Option<Value> {
        let value: Value = serde_json::from_slice(line).ok().unwrap_or(Value::Null);
        let id = value.get("id").and_then(Value::as_str).map(str::to_owned);
        let refuse = |code: RefusalCode| Some(refusal_frame(id.as_deref(), code));
        if value.get("type").and_then(Value::as_str) != Some("updater") {
            return refuse(RefusalCode::Invalid);
        }
        let Ok(envelope) = serde_json::from_value::<UpdaterEnvelope>(value) else {
            return refuse(RefusalCode::Invalid);
        };
        if let Err(fault) = envelope.check(&SPOKEN_ENVELOPE_VERSIONS) {
            return refuse(fault.into());
        }
        let Some(node) = self.node.upgrade() else {
            return refuse(RefusalCode::Unavailable);
        };
        match node.link.send_updater(&NodeMessage::Updater(envelope)) {
            Ok(()) => None,
            Err(code) => refuse(code),
        }
    }

    /// A frame for the participant from the Gateway: an `updater` message or
    /// an `updater_refused` notice. Dropped when no participant is
    /// connected, or when it has stopped reading.
    pub fn deliver(&self, frame: &Value) {
        let state = self.lock();
        let Some(client) = &state.client else {
            return;
        };
        if client.out.try_send(frame.to_string()).is_err() {
            crate::log::warn(
                "update participant socket: dropped a message for the participant, which is not reading",
            );
        }
    }
}

/// Binds the socket owner-only (its directory is private unless configured
/// otherwise), replacing a socket an earlier run left (never
/// another kind of file). The returned path stays open while it is used.
fn bind(path: &Path) -> std::io::Result<(UnixListener, SocketPath)> {
    use std::os::unix::fs::DirBuilderExt;
    if let Some(parent) = path.parent() {
        std::fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(parent)?;
    }
    match std::fs::symlink_metadata(path) {
        Ok(metadata) if metadata.file_type().is_socket() => std::fs::remove_file(path)?,
        Ok(_) => {
            return Err(std::io::Error::other(format!(
                "{} exists and is not a socket",
                path.display()
            )));
        }
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
        Err(error) => return Err(error),
    }
    let bound = SocketPath::new(path)?;
    let listener = UnixListener::bind(&bound.path)?;
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))?;
    Ok((listener, bound))
}

#[cfg(test)]
mod tests;
