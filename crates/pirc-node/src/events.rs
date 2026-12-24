//! Each session's event stream on the node (`apps/gateway/src/events.ts`,
//! the node's half; the gateway's `events.rs` is the same port with replay
//! for its sockets): events get a sequence number within the session's
//! runner epoch, the newest events that fit within `capacity` and
//! [`BUFFER_MAX_BYTES`] serialized bytes are kept, and every event goes to
//! the global listeners (the link forwards them all to the gateway).
//!
//! Listeners run while the hub is locked, in sequence order, and must not
//! call back into the hub: they hand the event to a queue and return.

use std::collections::{HashMap, VecDeque};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, Weak};

use serde::Serialize;
use serde_json::{Map, Value};

use crate::util::now_ms;

/// One event (`GatewayEvent` in `types.ts`).
#[derive(Clone, Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SessionEvent {
    pub session_id: String,
    pub epoch: i64,
    pub sequence: u64,
    #[serde(rename = "type")]
    pub kind: String,
    pub data: Value,
    pub timestamp: i64,
}

impl SessionEvent {
    /// The `event` of a link `event` frame (`{...event}`).
    pub fn to_map(&self) -> Map<String, Value> {
        match serde_json::to_value(self) {
            Ok(Value::Object(map)) => map,
            _ => Map::new(),
        }
    }
}

/// A position in a session's stream.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
pub struct Cursor {
    pub epoch: i64,
    pub sequence: u64,
}

pub type Listener = Arc<dyn Fn(&SessionEvent) + Send + Sync>;

/// Serialized bytes of events kept per session, matching the gateway's
/// 8 MiB limit. A session keeps at most `capacity` events and at most this
/// many bytes, whichever is less; an event larger than the limit is not
/// kept.
pub const BUFFER_MAX_BYTES: usize = 8 * 1024 * 1024;

/// An event's serialized size as JSON, without building the text; `None`
/// when it cannot be measured.
fn json_size(event: &SessionEvent) -> Option<usize> {
    struct Count(usize);
    impl std::io::Write for Count {
        fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
            self.0 = self
                .0
                .checked_add(bytes.len())
                .ok_or_else(|| std::io::Error::other("event size overflow"))?;
            Ok(bytes.len())
        }
        fn flush(&mut self) -> std::io::Result<()> {
            Ok(())
        }
    }
    let mut count = Count(0);
    serde_json::to_writer(&mut count, event).ok()?;
    Some(count.0)
}

struct Stream {
    epoch: i64,
    sequence: u64,
    /// Each kept event and its serialized size.
    events: VecDeque<(Arc<SessionEvent>, usize)>,
    bytes: usize,
}

#[derive(Default)]
struct State {
    streams: HashMap<String, Stream>,
    global: HashMap<u64, Listener>,
}

pub struct EventHub {
    capacity: usize,
    max_bytes: usize,
    state: Mutex<State>,
    next_listener: AtomicU64,
}

/// The stream of `session_id`, created on first use; a newer epoch starts it over.
fn stream<'a>(state: &'a mut State, session_id: &str, epoch: i64) -> &'a mut Stream {
    let stream = state
        .streams
        .entry(session_id.to_owned())
        .or_insert_with(|| Stream {
            epoch,
            sequence: 0,
            events: VecDeque::new(),
            bytes: 0,
        });
    if epoch > stream.epoch {
        stream.epoch = epoch;
        stream.sequence = 0;
        stream.events.clear();
        stream.bytes = 0;
    }
    stream
}

impl EventHub {
    pub fn new(capacity: usize) -> Arc<Self> {
        Self::with_limits(capacity, BUFFER_MAX_BYTES)
    }

    fn with_limits(capacity: usize, max_bytes: usize) -> Arc<Self> {
        Arc::new(Self {
            capacity,
            max_bytes,
            state: Mutex::new(State::default()),
            next_listener: AtomicU64::new(0),
        })
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        self.state
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    /// Drop a deleted session's stream.
    pub fn forget(&self, session_id: &str) {
        self.lock().streams.remove(session_id);
    }

    /// Every event of every session (the link forwards them to the gateway).
    pub fn subscribe_all(self: &Arc<Self>, listener: Listener) -> Subscription {
        let key = self.next_listener.fetch_add(1, Ordering::Relaxed);
        self.lock().global.insert(key, listener);
        Subscription {
            hub: Arc::downgrade(self),
            key,
        }
    }

    /// Publish an event in `epoch` (an older epoch's event joins the
    /// current one, as in TS) and tell every listener.
    pub fn publish(&self, session_id: &str, epoch: i64, kind: &str, data: Value) -> SessionEvent {
        let mut state = self.lock();
        let (capacity, max_bytes) = (self.capacity, self.max_bytes);
        let stream = stream(&mut state, session_id, epoch);
        stream.sequence += 1;
        let event = Arc::new(SessionEvent {
            session_id: session_id.to_owned(),
            epoch: stream.epoch,
            sequence: stream.sequence,
            kind: kind.to_owned(),
            data,
            timestamp: now_ms(),
        });
        let size = if capacity == 0 {
            None
        } else {
            json_size(&event).filter(|&size| size <= max_bytes)
        };
        match size {
            Some(size) => {
                while stream.events.len() >= capacity || stream.bytes > max_bytes - size {
                    let (_, oldest) = stream
                        .events
                        .pop_front()
                        .expect("the limits imply a buffered event");
                    stream.bytes -= oldest;
                }
                stream.events.push_back((event.clone(), size));
                stream.bytes += size;
            }
            None => {
                // An event over the limit, or of unknown size, is not kept;
                // older events are no longer the newest suffix.
                stream.events.clear();
                stream.bytes = 0;
            }
        }
        // One failing listener must not stop the others or fail the
        // publisher (a runner would otherwise treat it as a crash).
        for listener in state.global.values() {
            let delivered =
                std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| listener(&event)));
            if delivered.is_err() {
                crate::log::error(&format!("event listener failed for {}", event.kind));
            }
        }
        (*event).clone()
    }

    /// The last event's position (a snapshot's `watermark`).
    pub fn watermark(&self, session_id: &str, epoch: i64) -> Cursor {
        let mut state = self.lock();
        let stream = stream(&mut state, session_id, epoch);
        Cursor {
            epoch: stream.epoch,
            sequence: stream.sequence,
        }
    }

    /// The kept events of a session, oldest first.
    pub fn buffered(&self, session_id: &str) -> Vec<Arc<SessionEvent>> {
        self.lock()
            .streams
            .get(session_id)
            .map(|stream| {
                stream
                    .events
                    .iter()
                    .map(|(event, _)| event.clone())
                    .collect()
            })
            .unwrap_or_default()
    }
}

/// A listener; dropping it unsubscribes.
pub struct Subscription {
    hub: Weak<EventHub>,
    key: u64,
}

impl Drop for Subscription {
    fn drop(&mut self) {
        if let Some(hub) = self.hub.upgrade() {
            hub.lock().global.remove(&self.key);
        }
    }
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn sequences_epochs_and_capacity() {
        let hub = EventHub::new(3);
        for n in 1..=4 {
            hub.publish("s", 0, "e", json!(n));
        }
        let kept: Vec<_> = hub.buffered("s").iter().map(|e| e.sequence).collect();
        assert_eq!(kept, [2, 3, 4]);
        assert_eq!(
            hub.watermark("s", 0),
            Cursor {
                epoch: 0,
                sequence: 4
            }
        );
        // A newer epoch starts over.
        let event = hub.publish("s", 1, "e", json!(5));
        assert_eq!((event.epoch, event.sequence), (1, 1));
        assert_eq!(hub.buffered("s").len(), 1);
        // An older epoch's events join the current one.
        assert_eq!(hub.publish("s", 0, "e", json!(6)).epoch, 1);
        hub.forget("s");
        assert_eq!(
            hub.watermark("s", 0),
            Cursor {
                epoch: 0,
                sequence: 0
            }
        );
    }

    fn sample(data: &Value) -> SessionEvent {
        SessionEvent {
            session_id: "s".into(),
            epoch: 0,
            sequence: 1,
            kind: "e".into(),
            data: data.clone(),
            timestamp: now_ms(),
        }
    }

    #[test]
    fn byte_limit_evicts_oldest_events() {
        let data = json!("x".repeat(100));
        let size = json_size(&sample(&data)).expect("measurable");
        assert_eq!(size, serde_json::to_vec(&sample(&data)).unwrap().len());
        // Room for two and a half events: the oldest go first.
        let hub = EventHub::with_limits(100, size * 5 / 2);
        for _ in 1..=4 {
            hub.publish("s", 0, "e", data.clone());
        }
        let kept: Vec<_> = hub.buffered("s").iter().map(|e| e.sequence).collect();
        assert_eq!(kept, [3, 4]);
        assert_eq!(
            hub.watermark("s", 0),
            Cursor {
                epoch: 0,
                sequence: 4
            }
        );
    }

    #[test]
    fn an_event_over_the_byte_limit_is_not_kept() {
        let small = json!("x".repeat(100));
        let size = json_size(&sample(&small)).expect("measurable");
        let hub = EventHub::with_limits(100, size * 5 / 2);
        let seen = Arc::new(Mutex::new(Vec::new()));
        let sink = seen.clone();
        let subscription = hub.subscribe_all(Arc::new(move |event| {
            sink.lock().unwrap().push((event.epoch, event.sequence));
        }));
        hub.publish("s", 0, "e", small.clone());
        hub.publish("s", 0, "e", small.clone());
        let kept: Vec<_> = hub.buffered("s").iter().map(|e| e.sequence).collect();
        assert_eq!(kept, [1, 2]);
        // An event larger than the limit is delivered and numbered, not kept.
        let large = hub.publish("s", 0, "e", json!("y".repeat(size * 3)));
        assert_eq!((large.epoch, large.sequence), (0, 3));
        assert!(hub.buffered("s").is_empty());
        assert_eq!(
            hub.watermark("s", 0),
            Cursor {
                epoch: 0,
                sequence: 3
            }
        );
        // A following small event is kept and numbered after it.
        let next = hub.publish("s", 0, "e", small.clone());
        assert_eq!((next.epoch, next.sequence), (0, 4));
        let kept = hub.buffered("s");
        assert_eq!(kept.len(), 1);
        assert_eq!(kept[0].sequence, 4);
        drop(subscription);
        assert_eq!(*seen.lock().unwrap(), [(0, 1), (0, 2), (0, 3), (0, 4)]);
    }

    #[test]
    fn zero_capacity_keeps_no_events_but_delivers_them() {
        let hub = EventHub::with_limits(0, BUFFER_MAX_BYTES);
        let seen = Arc::new(Mutex::new(Vec::new()));
        let sink = seen.clone();
        let subscription = hub.subscribe_all(Arc::new(move |event| {
            sink.lock().unwrap().push((event.epoch, event.sequence));
        }));
        let first = hub.publish("s", 0, "e", json!(1));
        let second = hub.publish("s", 0, "e", json!(2));
        assert_eq!((first.epoch, first.sequence), (0, 1));
        assert_eq!((second.epoch, second.sequence), (0, 2));
        assert!(hub.buffered("s").is_empty());
        assert_eq!(
            hub.watermark("s", 0),
            Cursor {
                epoch: 0,
                sequence: 2
            }
        );
        drop(subscription);
        assert_eq!(*seen.lock().unwrap(), [(0, 1), (0, 2)]);
    }

    #[test]
    fn escaping_counts_toward_the_byte_limit() {
        // Every byte here becomes six bytes in JSON (`\u0001`).
        let data = json!("\u{1}".repeat(64));
        let event = sample(&data);
        let size = json_size(&event).expect("measurable");
        assert_eq!(size, serde_json::to_vec(&event).unwrap().len());
        assert!(size > event.data.as_str().unwrap().len() * 6);
        let hub = EventHub::with_limits(100, size * 5 / 2);
        for _ in 1..=3 {
            hub.publish("s", 0, "e", data.clone());
        }
        let kept: Vec<_> = hub.buffered("s").iter().map(|e| e.sequence).collect();
        assert_eq!(kept, [2, 3]);
    }

    #[test]
    fn byte_limit_keeps_numbering_delivery_and_epochs() {
        let data = json!("x".repeat(100));
        let size = json_size(&sample(&data)).expect("measurable");
        let hub = EventHub::with_limits(100, size * 5 / 2);
        let seen = Arc::new(Mutex::new(Vec::new()));
        let sink = seen.clone();
        let subscription = hub.subscribe_all(Arc::new(move |event| {
            sink.lock().unwrap().push((event.epoch, event.sequence));
        }));
        for _ in 1..=3 {
            hub.publish("s", 0, "e", data.clone());
        }
        let kept: Vec<_> = hub.buffered("s").iter().map(|e| e.sequence).collect();
        assert_eq!(kept, [2, 3]);
        // A newer epoch clears events and the byte count.
        let next = hub.publish("s", 1, "e", data.clone());
        assert_eq!((next.epoch, next.sequence), (1, 1));
        let second = hub.publish("s", 1, "e", data.clone());
        assert_eq!((second.epoch, second.sequence), (1, 2));
        let kept: Vec<_> = hub.buffered("s").iter().map(|e| e.sequence).collect();
        assert_eq!(kept, [1, 2]);
        // An older epoch's event joins the current epoch and numbering.
        let older = hub.publish("s", 0, "e", data.clone());
        assert_eq!((older.epoch, older.sequence), (1, 3));
        let kept: Vec<_> = hub.buffered("s").iter().map(|e| e.sequence).collect();
        assert_eq!(kept, [2, 3]);
        assert_eq!(
            hub.watermark("s", 0),
            Cursor {
                epoch: 1,
                sequence: 3
            }
        );
        drop(subscription);
        assert_eq!(
            *seen.lock().unwrap(),
            [(0, 1), (0, 2), (0, 3), (1, 1), (1, 2), (1, 3)]
        );
    }

    // events-reducer.test.ts: "isolates a failing subscriber..."
    #[test]
    fn isolates_a_failing_listener() {
        let hub = EventHub::new(10);
        let seen = Arc::new(Mutex::new(Vec::new()));
        let failing = hub.subscribe_all(Arc::new(|_| panic!("listener failure")));
        let sink = seen.clone();
        let global = hub.subscribe_all(Arc::new(move |event| {
            sink.lock().unwrap().push(event.to_map());
        }));
        let event = hub.publish("s", 2, "pi_event", json!({ "type": "agent_start" }));
        assert_eq!(event.sequence, 1);
        drop(failing);
        drop(global);
        hub.publish("s", 2, "pi_event", json!({}));
        let seen = seen.lock().unwrap();
        assert_eq!(seen.len(), 1);
        assert_eq!(
            Value::Object(seen[0].clone()),
            json!({ "sessionId": "s", "epoch": 2, "sequence": 1, "type": "pi_event",
                "data": { "type": "agent_start" }, "timestamp": event.timestamp })
        );
    }
}
