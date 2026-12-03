//! The Node side of the external content reader (plans/security.md, Step
//! 3b): the page a session's `web_read` loaded goes to the Gateway as a
//! [`NodeMessage::ReaderStart`], whose reader model answers with a digest
//! ([`GatewayMessage::ReaderEnd`](pirc_protocol::GatewayMessage::ReaderEnd)).
//! The runner sends it itself (see `runner::side`): the page's text and
//! links never pass through the agent.
//!
//! Every read gets exactly one answer: the Gateway's; `gateway_offline`
//! while the link is not registered, when the frame cannot be sent or when
//! the link drops mid-read; `gateway_timeout` after [`READER_TIMEOUT`];
//! `too_many_requests` beyond [`MAX_PENDING`] reads waiting on the node.
//! A read whose asker stops waiting before the answer (it was aborted, or
//! timed out) tells the Gateway with [`NodeMessage::ReaderCancel`], so the
//! reader run stops there too.

use std::collections::HashMap;
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::Duration;

use pirc_protocol::{NodeMessage, ReaderDigest, ReaderError};
use tokio::sync::oneshot;

use crate::services::WeakNode;
use crate::util::uuid;

/// Reads waiting for the Gateway, node-wide: as many as the Gateway runs
/// for one Node.
pub const MAX_PENDING: usize = pirc_protocol::reader::READS_PER_NODE_MAX;
/// How long a read waits for its digest: the reader is one model call.
pub const READER_TIMEOUT: Duration = Duration::from_secs(180);

const NOT_CONNECTED: &str = "This node is not connected to the gateway";
const DROPPED: &str = "The gateway connection dropped; the digest was not received";

/// A page for the reader, as [`NodeMessage::ReaderStart`] carries it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ReaderRequest {
    /// The session whose `web_read` this is (the runner's, never the
    /// agent's word).
    pub session: String,
    pub url: String,
    pub final_url: String,
    pub title: String,
    /// Already cut to the reader's limit.
    pub text: String,
    pub links: Vec<String>,
    pub question: Option<String>,
}

pub fn reader_error(code: &str, message: &str) -> ReaderError {
    ReaderError {
        code: code.to_owned(),
        message: message.to_owned(),
    }
}

/// The browser error status of a reader error.
pub fn status_of(error: &ReaderError) -> u16 {
    match error.code.as_str() {
        "reader_unavailable" | "gateway_offline" => 503,
        "gateway_timeout" => 504,
        "too_many_requests" => 429,
        _ => 502,
    }
}

type Answer = Result<ReaderDigest, ReaderError>;
type Sender = Arc<dyn Fn(&NodeMessage) -> bool + Send + Sync>;

#[derive(Default)]
struct State {
    connected: bool,
    pending: HashMap<String, oneshot::Sender<Answer>>,
}

pub struct Reader {
    send: Sender,
    timeout: Duration,
    state: Arc<Mutex<State>>,
}

impl Reader {
    pub fn new(node: WeakNode) -> Self {
        Self::with_sender(
            Arc::new(move |message| {
                node.upgrade().is_some_and(|node| {
                    if let NodeMessage::ReaderStart { session, .. } = message
                        && node.session_mode(session).is_err()
                    {
                        return false;
                    }
                    node.link.send_agent_frame(message)
                })
            }),
            READER_TIMEOUT,
        )
    }

    /// A reader channel with its own frame sender (tests).
    pub fn with_sender(send: Sender, timeout: Duration) -> Self {
        Self {
            send,
            timeout,
            state: Arc::default(),
        }
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        self.state
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    /// The link is registered.
    pub fn connect(&self) {
        self.lock().connected = true;
    }

    /// Whether the link is registered: a read without it fails before the
    /// page is loaded.
    pub fn connected(&self) -> bool {
        self.lock().connected
    }

    /// The link is gone: waiting reads are answered offline.
    pub fn disconnect(&self) {
        let pending: Vec<_> = {
            let mut state = self.lock();
            state.connected = false;
            state.pending.drain().collect()
        };
        for (_, waiter) in pending {
            let _ = waiter.send(Err(reader_error("gateway_offline", DROPPED)));
        }
    }

    /// A `reader_end` frame. One for no read waiting (late, or never asked)
    /// is dropped.
    pub fn receive(&self, request_id: &str, result: Answer) {
        let waiter = self.lock().pending.remove(request_id);
        if let Some(waiter) = waiter {
            let _ = waiter.send(result);
        }
    }

    /// A read waiting under `request_id`, as [`Reader::read`] leaves one
    /// (tests of the link).
    #[cfg(test)]
    pub(crate) fn expect(&self, request_id: &str) -> oneshot::Receiver<Answer> {
        let (waiter, answer) = oneshot::channel();
        self.lock().pending.insert(request_id.to_owned(), waiter);
        answer
    }

    /// Ask the Gateway's reader for the digest of `request`'s page.
    pub async fn read(&self, request: ReaderRequest) -> Answer {
        let request_id = uuid();
        let answer = {
            let mut state = self.lock();
            if !state.connected {
                return Err(reader_error("gateway_offline", NOT_CONNECTED));
            }
            if state.pending.len() >= MAX_PENDING {
                return Err(reader_error(
                    "too_many_requests",
                    "Too many page reads are waiting for the gateway on this node",
                ));
            }
            let (waiter, answer) = oneshot::channel();
            state.pending.insert(request_id.clone(), waiter);
            answer
        };
        // A read whose asker went away (aborted, its runner exited) or
        // stopped waiting is not kept, and the Gateway is told.
        let mut forget = Forget {
            state: &self.state,
            send: &self.send,
            request_id: &request_id,
            sent: false,
        };
        let frame = NodeMessage::ReaderStart {
            request_id: request_id.clone(),
            session: request.session,
            url: request.url,
            final_url: request.final_url,
            title: request.title,
            text: request.text,
            links: request.links,
            question: request.question,
        };
        if !(self.send)(&frame) {
            return Err(reader_error("gateway_offline", NOT_CONNECTED));
        }
        forget.sent = true;
        drop(frame);
        match tokio::time::timeout(self.timeout, answer).await {
            Ok(Ok(answer)) => answer,
            // Only `disconnect` drops a waiter without answering it.
            Ok(Err(_)) => Err(reader_error("gateway_offline", DROPPED)),
            Err(_) => Err(reader_error(
                "gateway_timeout",
                "The gateway did not send the digest in time",
            )),
        }
    }
}

/// Removes a read's waiter when the read ends. A read that was sent and is
/// still waiting then (no answer, no disconnect) was abandoned: the Gateway
/// is sent [`NodeMessage::ReaderCancel`], once and without waiting.
struct Forget<'a> {
    state: &'a Mutex<State>,
    send: &'a Sender,
    request_id: &'a str,
    /// The `reader_start` frame was sent.
    sent: bool,
}

impl Drop for Forget<'_> {
    fn drop(&mut self) {
        let waiting = self
            .state
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .pending
            .remove(self.request_id)
            .is_some();
        if waiting && self.sent {
            // Best effort: a lost cancel only lets the Gateway finish a
            // read nobody reads.
            let _ = (self.send)(&NodeMessage::ReaderCancel {
                request_id: self.request_id.to_owned(),
            });
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn recorder(accept: bool) -> (Arc<Reader>, Arc<Mutex<Vec<NodeMessage>>>) {
        let sent = Arc::new(Mutex::new(Vec::new()));
        let sink = sent.clone();
        let reader = Reader::with_sender(
            Arc::new(move |message: &NodeMessage| {
                sink.lock().unwrap().push(message.clone());
                accept
            }),
            Duration::from_millis(50),
        );
        (Arc::new(reader), sent)
    }

    fn request() -> ReaderRequest {
        ReaderRequest {
            session: "s".into(),
            url: "https://example.com/a".into(),
            final_url: "https://example.com/b".into(),
            title: "B".into(),
            text: "Hello".into(),
            links: vec!["https://example.com/c".into()],
            question: Some("When?".into()),
        }
    }

    fn sent_id(sent: &Mutex<Vec<NodeMessage>>, index: usize) -> String {
        match &sent.lock().unwrap()[index] {
            NodeMessage::ReaderStart { request_id, .. } => request_id.clone(),
            other => panic!("unexpected {other:?}"),
        }
    }

    async fn sent(sent: &Mutex<Vec<NodeMessage>>, count: usize) {
        while sent.lock().unwrap().len() < count {
            tokio::task::yield_now().await;
        }
    }

    #[tokio::test]
    async fn sends_the_page_and_resolves_on_its_answer() {
        let (reader, frames) = recorder(true);
        assert_eq!(
            reader.read(request()).await.unwrap_err().code,
            "gateway_offline"
        );
        assert!(frames.lock().unwrap().is_empty(), "nothing sent offline");
        reader.connect();
        let reading = tokio::spawn({
            let reader = reader.clone();
            async move { reader.read(request()).await }
        });
        sent(&frames, 1).await;
        let id = sent_id(&frames, 0);
        assert_eq!(
            serde_json::to_value(&frames.lock().unwrap()[0]).unwrap(),
            serde_json::json!({ "type": "reader_start", "requestId": id, "session": "s",
                "url": "https://example.com/a", "finalUrl": "https://example.com/b",
                "title": "B", "text": "Hello", "links": ["https://example.com/c"],
                "question": "When?" })
        );
        // An answer to another read is not this one's.
        reader.receive("other", Ok(ReaderDigest::default()));
        let digest = ReaderDigest {
            title: Some("T".into()),
            facts: vec!["f".into()],
            answer: None,
            links: Vec::new(),
        };
        reader.receive(&id, Ok(digest.clone()));
        assert_eq!(reading.await.unwrap(), Ok(digest));
        assert!(reader.lock().pending.is_empty());
    }

    #[tokio::test]
    async fn times_out_drops_and_limits() {
        let (reader, frames) = recorder(true);
        reader.connect();
        assert_eq!(
            reader.read(request()).await.unwrap_err().code,
            "gateway_timeout"
        );
        assert!(reader.lock().pending.is_empty());
        // The Gateway is told that nobody waits for this read any more.
        let id = sent_id(&frames, 0);
        assert_eq!(
            frames.lock().unwrap()[1],
            NodeMessage::ReaderCancel { request_id: id }
        );
        let reading = tokio::spawn({
            let reader = reader.clone();
            async move { reader.read(request()).await }
        });
        sent(&frames, 3).await;
        reader.disconnect();
        assert_eq!(reading.await.unwrap().unwrap_err().code, "gateway_offline");
        assert!(!reader.connected());
        // A read the link dropped is not cancelled.
        assert_eq!(frames.lock().unwrap().len(), 3);

        let (refusing, refused) = recorder(false);
        refusing.connect();
        assert_eq!(
            refusing.read(request()).await.unwrap_err().code,
            "gateway_offline"
        );
        assert!(refusing.lock().pending.is_empty());
        // A read never sent is not cancelled either.
        assert_eq!(refused.lock().unwrap().len(), 1);

        let (full, _) = recorder(true);
        full.connect();
        for index in 0..MAX_PENDING {
            full.lock()
                .pending
                .insert(index.to_string(), oneshot::channel().0);
        }
        assert_eq!(
            full.read(request()).await.unwrap_err().code,
            "too_many_requests"
        );
    }

    #[tokio::test]
    async fn an_abandoned_read_is_forgotten() {
        let (reader, frames) = recorder(true);
        reader.connect();
        let reader2 = reader.clone();
        let reading = tokio::spawn(async move { reader2.read(request()).await });
        sent(&frames, 1).await;
        reading.abort();
        let _ = reading.await;
        assert!(reader.lock().pending.is_empty());
        let id = sent_id(&frames, 0);
        assert_eq!(
            frames.lock().unwrap()[1..],
            [NodeMessage::ReaderCancel {
                request_id: id.clone()
            }]
        );
        // Its late answer goes nowhere.
        reader.receive(&id, Ok(ReaderDigest::default()));

        // An answered read is not cancelled.
        let reading = tokio::spawn({
            let reader = reader.clone();
            async move { reader.read(request()).await }
        });
        sent(&frames, 3).await;
        reader.receive(&sent_id(&frames, 2), Ok(ReaderDigest::default()));
        assert!(reading.await.unwrap().is_ok());
        assert_eq!(frames.lock().unwrap().len(), 3);
    }

    #[test]
    fn the_node_waits_for_no_more_reads_than_the_gateway_runs() {
        assert_eq!(MAX_PENDING, pirc_protocol::reader::READS_PER_NODE_MAX);
    }

    #[test]
    fn statuses() {
        for (code, status) in [
            ("reader_unavailable", 503),
            ("gateway_offline", 503),
            ("gateway_timeout", 504),
            ("too_many_requests", 429),
            ("reader_invalid_output", 502),
            ("budget_exceeded", 502),
        ] {
            assert_eq!(status_of(&reader_error(code, "m")), status, "{code}");
        }
    }
}
