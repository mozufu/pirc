//! A WebSocket's sending half as the TS gateway used the `ws` library: sends
//! never wait, the bytes not yet written are counted (`bufferedAmount`), and
//! a close frame ends the queue.

use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Weak};
use std::time::Duration;

use axum::extract::ws::{CloseFrame, Message, WebSocket};
use futures_util::sink::Sink;
use futures_util::stream::SplitStream;
use futures_util::{SinkExt, StreamExt};
use tokio::sync::{Notify, mpsc};

pub(crate) enum Outgoing {
    Text(String),
    Close(u16, String),
}

pub struct Outbox {
    queue: mpsc::UnboundedSender<Outgoing>,
    buffered: AtomicUsize,
    open: AtomicBool,
    /// The client asked for a frame of its own with each ping.
    keepalive: AtomicBool,
    closed: Notify,
    cancel: Arc<Notify>,
    /// Asks the writer for a WebSocket ping.
    ping: Arc<Notify>,
    /// Messages received from the peer, pongs included.
    heard: AtomicU64,
}

impl Outbox {
    /// Split `socket`: the returned outbox sends (from a writer task), the
    /// stream receives.
    pub fn start(socket: WebSocket) -> (Arc<Self>, SplitStream<WebSocket>) {
        let (sink, stream) = socket.split();
        let (queue, receiver) = mpsc::unbounded_channel();
        let cancel = Arc::new(Notify::new());
        let ping = Arc::new(Notify::new());
        let outbox = Arc::new(Self {
            queue,
            buffered: AtomicUsize::new(0),
            open: AtomicBool::new(true),
            keepalive: AtomicBool::new(false),
            closed: Notify::new(),
            cancel: cancel.clone(),
            ping: ping.clone(),
            heard: AtomicU64::new(0),
        });
        tokio::spawn(write(Arc::downgrade(&outbox), cancel, ping, sink, receiver));
        (outbox, stream)
    }

    /// An outbox with no socket behind it: what it is asked to send queues
    /// in the returned receiver, where a test can count it.
    #[cfg(test)]
    pub(crate) fn detached() -> (Arc<Self>, mpsc::UnboundedReceiver<Outgoing>) {
        let (queue, receiver) = mpsc::unbounded_channel();
        let outbox = Arc::new(Self {
            queue,
            buffered: AtomicUsize::new(0),
            open: AtomicBool::new(true),
            keepalive: AtomicBool::new(false),
            closed: Notify::new(),
            cancel: Arc::new(Notify::new()),
            ping: Arc::new(Notify::new()),
            heard: AtomicU64::new(0),
        });
        (outbox, receiver)
    }

    /// Count `bytes` as queued and unwritten (a stalled link).
    #[cfg(test)]
    pub(crate) fn pretend_buffered(&self, bytes: usize) {
        self.buffered.fetch_add(bytes, Ordering::AcqRel);
    }

    /// Ask the peer to answer; [`Outbox::heard`] moves when it does.
    pub fn ping(&self) {
        self.ping.notify_one();
    }

    /// How many messages the peer has sent.
    pub fn heard(&self) -> u64 {
        self.heard.load(Ordering::Acquire)
    }

    /// The peer sent a message.
    pub(crate) fn note_heard(&self) {
        self.heard.fetch_add(1, Ordering::AcqRel);
    }

    /// Send [`KEEPALIVE_FRAME`] with each ping from now on: a client cannot
    /// see pings, so this is how it knows a quiet connection is alive.
    pub fn enable_keepalive(&self) {
        self.keepalive.store(true, Ordering::Release);
    }

    pub fn is_open(&self) -> bool {
        self.open.load(Ordering::Acquire)
    }

    /// Bytes queued and not yet written.
    pub fn buffered(&self) -> usize {
        self.buffered.load(Ordering::Acquire)
    }

    /// Queue a text frame; `false` once the socket is closing.
    pub fn send(&self, text: String) -> bool {
        if !self.is_open() {
            return false;
        }
        self.buffered.fetch_add(text.len(), Ordering::AcqRel);
        if self.queue.send(Outgoing::Text(text)).is_err() {
            self.mark_closed();
            return false;
        }
        true
    }

    /// Send a close frame after what is queued; later sends are dropped.
    /// The reason is cut to 123 bytes (the protocol's limit).
    pub fn close(&self, code: u16, reason: &str) {
        if self.open.swap(false, Ordering::AcqRel) {
            let mut end = reason.len().min(123);
            while !reason.is_char_boundary(end) {
                end -= 1;
            }
            let _ = self
                .queue
                .send(Outgoing::Close(code, reason[..end].to_owned()));
            self.closed.notify_waiters();
        }
    }

    fn mark_closed(&self) {
        self.open.store(false, Ordering::Release);
        self.stop();
        self.closed.notify_waiters();
    }

    fn stop(&self) {
        self.cancel.notify_one();
    }

    /// Resolves once the socket is closing.
    pub async fn closing(&self) {
        let notified = self.closed.notified();
        if !self.is_open() {
            return;
        }
        notified.await;
    }
}

impl Drop for Outbox {
    fn drop(&mut self) {
        self.cancel.notify_one();
    }
}

async fn write<S>(
    outbox: Weak<Outbox>,
    cancel: Arc<Notify>,
    ping: Arc<Notify>,
    mut sink: S,
    mut receiver: mpsc::UnboundedReceiver<Outgoing>,
) where
    S: Sink<Message> + Unpin,
{
    let mut keepalive =
        tokio::time::interval_at(tokio::time::Instant::now() + PING_INTERVAL, PING_INTERVAL);
    keepalive.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    loop {
        let item = tokio::select! {
            item = receiver.recv() => item,
            () = cancel.notified() => break,
            () = async {
                tokio::select! {
                    () = ping.notified() => {}
                    _ = keepalive.tick() => {}
                }
            } => {
                let sent = tokio::select! {
                    sent = sink.send(Message::Ping(Default::default())) => sent.is_ok(),
                    () = cancel.notified() => false,
                };
                if !sent {
                    break;
                }
                if outbox
                    .upgrade()
                    .is_some_and(|outbox| outbox.keepalive.load(Ordering::Acquire))
                {
                    let sent = tokio::select! {
                        sent = sink.send(Message::Text(KEEPALIVE_FRAME.into())) => Some(sent),
                        () = cancel.notified() => None,
                    };
                    if !matches!(sent, Some(Ok(()))) {
                        break;
                    }
                }
                continue;
            }
        };
        let Some(item) = item else {
            break;
        };
        match item {
            Outgoing::Text(text) => {
                let length = text.len();
                let sent = tokio::select! {
                    sent = sink.send(Message::Text(text.into())) => Some(sent),
                    () = cancel.notified() => None,
                };
                if let Some(outbox) = outbox.upgrade() {
                    outbox.buffered.fetch_sub(length, Ordering::AcqRel);
                }
                if !matches!(sent, Some(Ok(()))) {
                    break;
                }
            }
            Outgoing::Close(code, reason) => {
                tokio::select! {
                    _ = sink.send(Message::Close(Some(CloseFrame {
                        code,
                        reason: reason.into(),
                    }))) => {}
                    () = cancel.notified() => {}
                }
                break;
            }
        }
    }
    if let Some(outbox) = outbox.upgrade() {
        outbox.mark_closed();
    }
    // A peer's close frame queues the reply to be flushed by the sink. The
    // bounded wait keeps a stalled peer from holding the task and socket.
    let _ = tokio::time::timeout(CLOSE_GRACE, sink.close()).await;
}

/// How often every socket is pinged: a connection that carries nothing else
/// is otherwise closed by a proxy (nginx after 60 s).
const PING_INTERVAL: Duration = Duration::from_secs(25);

/// The frame a socket that asked for keepalives gets with each ping.
const KEEPALIVE_FRAME: &str = r#"{"type":"keepalive"}"#;

/// How long a closing socket waits for the peer's close frame.
const CLOSE_GRACE: Duration = Duration::from_secs(5);

/// What the receive loop saw.
pub enum Received {
    Text(String),
    Binary(Vec<u8>),
    /// Larger than the socket's message limit.
    TooLarge,
}

/// Run `on_message` for each message until the socket ends (the peer's
/// close, an error, or our own close and then the peer's answer).
pub async fn receive(
    outbox: &Outbox,
    stream: &mut SplitStream<WebSocket>,
    mut on_message: impl FnMut(Received),
) {
    loop {
        let next = tokio::select! {
            next = stream.next() => next,
            () = outbox.closing() => break,
        };
        if matches!(next, Some(Ok(_))) {
            outbox.note_heard();
        }
        match next {
            Some(Ok(Message::Text(text))) => on_message(Received::Text(text.to_string())),
            Some(Ok(Message::Binary(bytes))) => on_message(Received::Binary(bytes.to_vec())),
            Some(Ok(Message::Close(_))) | None => {
                outbox.mark_closed();
                return;
            }
            Some(Ok(_)) => {}
            // tungstenite's `CapacityError`, which axum does not expose.
            Some(Err(error)) if error.to_string().contains("Space limit exceeded") => {
                on_message(Received::TooLarge);
                break;
            }
            Some(Err(_)) => {
                outbox.mark_closed();
                return;
            }
        }
    }
    // Our close: wait (a little) for the peer's.
    let _ = tokio::time::timeout(CLOSE_GRACE, async {
        while let Some(Ok(message)) = stream.next().await {
            if matches!(message, Message::Close(_)) {
                break;
            }
        }
    })
    .await;
    outbox.stop();
}

#[cfg(test)]
mod tests {
    use super::*;

    use std::future::Future;
    use std::net::SocketAddr;
    use std::pin::Pin;
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::{Arc, Weak};
    use std::task::{Context, Poll};
    use std::time::Duration;

    use axum::Router;
    use axum::extract::State;
    use axum::extract::ws::WebSocketUpgrade;
    use axum::response::Response;
    use axum::routing::any;
    use futures_util::Sink;
    use futures_util::{SinkExt, StreamExt};
    use tokio::net::TcpStream;
    use tokio::sync::{mpsc, oneshot};
    use tokio_tungstenite::tungstenite::Message as ClientMessage;
    use tokio_tungstenite::tungstenite::client::IntoClientRequest;
    use tokio_tungstenite::tungstenite::protocol::CloseFrame;
    use tokio_tungstenite::{MaybeTlsStream, WebSocketStream};

    type SocketFuture = Pin<Box<dyn Future<Output = ()> + Send>>;
    type SharedHandler = Arc<dyn Fn(WebSocket) -> SocketFuture + Send + Sync>;
    type Client = WebSocketStream<MaybeTlsStream<TcpStream>>;

    async fn upgrade(State(handler): State<SharedHandler>, upgrade: WebSocketUpgrade) -> Response {
        upgrade.on_upgrade(move |socket| handler(socket))
    }

    async fn serve(
        handler: impl Fn(WebSocket) -> SocketFuture + Send + Sync + 'static,
    ) -> (SocketAddr, tokio::task::JoinHandle<()>) {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let handler: SharedHandler = Arc::new(handler);
        let router = Router::new()
            .route("/socket", any(upgrade))
            .with_state(handler);
        let server = tokio::spawn(async move {
            axum::serve(listener, router).await.unwrap();
        });
        (address, server)
    }

    async fn connect(address: SocketAddr) -> Client {
        let request = format!("ws://{address}/socket")
            .into_client_request()
            .unwrap();
        tokio_tungstenite::connect_async(request).await.unwrap().0
    }

    async fn next(socket: &mut Client) -> Option<ClientMessage> {
        tokio::time::timeout(Duration::from_secs(1), socket.next())
            .await
            .expect("a frame in time")
            .transpose()
            .expect("a valid frame")
    }

    async fn released(weak: Weak<Outbox>) {
        tokio::time::timeout(Duration::from_secs(1), async {
            while weak.strong_count() > 0 {
                tokio::task::yield_now().await;
            }
        })
        .await
        .expect("the outbox is released");
    }

    fn close_frame(code: u16, reason: &str) -> ClientMessage {
        ClientMessage::Close(Some(CloseFrame {
            code: code.into(),
            reason: reason.to_owned().into(),
        }))
    }

    #[tokio::test]
    async fn an_idle_socket_is_pinged_within_thirty_seconds() {
        let held = Arc::new(Notify::new());
        let release = held.clone();
        let (address, server) = serve(move |socket| {
            let held = held.clone();
            Box::pin(async move {
                let (outbox, mut stream) = Outbox::start(socket);
                tokio::select! {
                    () = receive(&outbox, &mut stream, |_| {}) => {}
                    () = held.notified() => {}
                }
            })
        })
        .await;
        let mut client = connect(address).await;
        // Nothing is sent by either side: only time passes. The clock stands
        // still while the frame is on its way, so it cannot run on by itself.
        for round in 1..=3 {
            tokio::time::pause();
            tokio::time::advance(Duration::from_secs(30)).await;
            tokio::time::resume();
            let frame = tokio::time::timeout(Duration::from_secs(20), client.next())
                .await
                .expect("a frame in time")
                .expect("a frame")
                .expect("a valid frame");
            assert!(
                matches!(frame, ClientMessage::Ping(_)),
                "round {round}: {frame:?}"
            );
        }
        release.notify_waiters();
        server.abort();
    }

    #[tokio::test]
    async fn a_peer_close_is_answered_and_releases_the_socket() {
        let (weak_tx, mut weak_rx) = mpsc::unbounded_channel();
        let hold = Arc::new(Notify::new());
        let held = hold.clone();
        let (address, server) = serve(move |socket| {
            let weak_tx = weak_tx.clone();
            let held = held.clone();
            Box::pin(async move {
                let (outbox, mut stream) = Outbox::start(socket);
                let _ = weak_tx.send(Arc::downgrade(&outbox));
                receive(&outbox, &mut stream, |_| {}).await;
                // Hold both halves until the test has seen the answer.
                held.notified().await;
                drop(stream);
                drop(outbox);
            })
        })
        .await;
        let mut client = connect(address).await;
        let weak = weak_rx.recv().await.unwrap();
        client.send(close_frame(1000, "bye")).await.unwrap();
        match next(&mut client)
            .await
            .expect("the peer's close is answered")
        {
            ClientMessage::Close(Some(frame)) => assert_eq!(u16::from(frame.code), 1000),
            other => panic!("expected a close frame, got {other:?}"),
        }
        assert!(
            weak.upgrade().is_some(),
            "the answer does not wait for the outbox to drop"
        );
        hold.notify_one();
        released(weak).await;
        assert!(
            next(&mut client).await.is_none(),
            "the server closes the connection"
        );
        server.abort();
    }

    #[tokio::test]
    async fn server_close_sends_queued_text_before_its_close_frame() {
        let (weak_tx, mut weak_rx) = mpsc::unbounded_channel();
        let (address, server) = serve(move |socket| {
            let weak_tx = weak_tx.clone();
            Box::pin(async move {
                let (outbox, mut stream) = Outbox::start(socket);
                let _ = weak_tx.send(Arc::downgrade(&outbox));
                assert!(outbox.send("first".to_owned()));
                outbox.close(1001, "going away");
                receive(&outbox, &mut stream, |_| {}).await;
                drop(stream);
                drop(outbox);
            })
        })
        .await;
        let mut client = connect(address).await;
        let weak = weak_rx.recv().await.unwrap();
        match next(&mut client).await.expect("the queued text is sent") {
            ClientMessage::Text(text) => assert_eq!(text.as_str(), "first"),
            other => panic!("expected text first, got {other:?}"),
        }
        match next(&mut client).await.expect("the close is sent") {
            ClientMessage::Close(Some(frame)) => {
                assert_eq!(u16::from(frame.code), 1001);
                assert_eq!(frame.reason.as_str(), "going away");
            }
            other => panic!("expected a close frame, got {other:?}"),
        }
        assert!(
            next(&mut client).await.is_none(),
            "the server closes the connection"
        );
        released(weak).await;
        server.abort();
    }

    #[tokio::test]
    async fn repeated_peer_closes_are_answered_and_released() {
        const ROUNDS: usize = 32;
        let (weak_tx, mut weak_rx) = mpsc::unbounded_channel();
        let (address, server) = serve(move |socket| {
            let weak_tx = weak_tx.clone();
            Box::pin(async move {
                let (outbox, mut stream) = Outbox::start(socket);
                let _ = weak_tx.send(Arc::downgrade(&outbox));
                receive(&outbox, &mut stream, |_| {}).await;
                drop(stream);
                drop(outbox);
            })
        })
        .await;
        for _ in 0..ROUNDS {
            let mut client = connect(address).await;
            let weak = weak_rx.recv().await.unwrap();
            client.send(close_frame(1000, "bye")).await.unwrap();
            match next(&mut client)
                .await
                .expect("the peer's close is answered")
            {
                ClientMessage::Close(Some(frame)) => assert_eq!(u16::from(frame.code), 1000),
                other => panic!("expected a close frame, got {other:?}"),
            }
            released(weak).await;
            assert!(
                next(&mut client).await.is_none(),
                "the server closes the connection"
            );
        }
        server.abort();
    }

    struct StalledSink {
        started: Option<oneshot::Sender<()>>,
        closed: Arc<AtomicBool>,
    }

    impl Sink<Message> for StalledSink {
        type Error = std::io::Error;

        fn poll_ready(
            self: Pin<&mut Self>,
            _cx: &mut Context<'_>,
        ) -> Poll<Result<(), Self::Error>> {
            Poll::Ready(Ok(()))
        }

        fn start_send(mut self: Pin<&mut Self>, _item: Message) -> Result<(), Self::Error> {
            if let Some(started) = self.started.take() {
                let _ = started.send(());
            }
            Ok(())
        }

        fn poll_flush(
            self: Pin<&mut Self>,
            _cx: &mut Context<'_>,
        ) -> Poll<Result<(), Self::Error>> {
            Poll::Pending
        }

        fn poll_close(
            self: Pin<&mut Self>,
            _cx: &mut Context<'_>,
        ) -> Poll<Result<(), Self::Error>> {
            self.closed.store(true, Ordering::Release);
            Poll::Ready(Ok(()))
        }
    }

    async fn stalled_write() -> (
        Arc<Outbox>,
        tokio::task::JoinHandle<()>,
        Arc<AtomicBool>,
        oneshot::Receiver<()>,
    ) {
        let (outbox, receiver) = Outbox::detached();
        let (started_tx, started_rx) = oneshot::channel();
        let closed = Arc::new(AtomicBool::new(false));
        assert!(outbox.send("stalled".to_owned()));
        let writer = tokio::spawn(write(
            Arc::downgrade(&outbox),
            outbox.cancel.clone(),
            outbox.ping.clone(),
            StalledSink {
                started: Some(started_tx),
                closed: closed.clone(),
            },
            receiver,
        ));
        (outbox, writer, closed, started_rx)
    }

    async fn wait_for_start(started: oneshot::Receiver<()>) {
        tokio::time::timeout(Duration::from_secs(1), started)
            .await
            .expect("the write starts")
            .unwrap();
    }

    async fn wait_for_writer(writer: tokio::task::JoinHandle<()>) {
        tokio::time::timeout(Duration::from_secs(1), writer)
            .await
            .expect("the writer stops")
            .unwrap();
    }

    #[tokio::test]
    async fn a_disconnect_cancels_a_stalled_write() {
        let (outbox, writer, closed, started) = stalled_write().await;
        wait_for_start(started).await;
        outbox.mark_closed();
        wait_for_writer(writer).await;
        assert!(closed.load(Ordering::Acquire));
    }

    #[tokio::test]
    async fn dropping_the_outbox_cancels_a_stalled_write() {
        let (outbox, writer, closed, started) = stalled_write().await;
        wait_for_start(started).await;
        drop(outbox);
        wait_for_writer(writer).await;
        assert!(closed.load(Ordering::Acquire));
    }
}
