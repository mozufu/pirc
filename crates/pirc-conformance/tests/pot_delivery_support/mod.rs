//! A chat node behind a relay that can lose or hold one frame of the node
//! link, and a user writing to a pot: for the windows in which a Gateway
//! stops or a link breaks while a message is on its way.

#![allow(dead_code)]

use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use futures_util::{SinkExt, StreamExt};
use pirc_conformance::{Api, Cluster, GatewayOptions, NodeOptions, browser_headers};
use serde_json::{Value, json};
use tokio::net::{TcpListener, TcpStream};
use tokio::task::{JoinHandle, JoinSet};
use tokio_tungstenite::{
    accept_hdr_async, connect_async,
    tungstenite::{
        Message,
        client::IntoClientRequest,
        handshake::server::{Request, Response},
    },
};

/// What the relay does with the first frame that matches.
#[derive(Clone, Copy, PartialEq)]
pub enum Fault {
    /// The Gateway's request to a URL containing this is never forwarded.
    LoseRequest(&'static str),
    /// The Node's answer to such a request is never forwarded.
    LoseAnswer(&'static str),
    /// Such a request never reaches the Node, and the link breaks.
    CutOn(&'static str),
    /// Such a request reaches the Node; the link breaks instead of carrying
    /// its answer.
    CutAfter(&'static str),
}

#[derive(Default)]
struct State {
    fault: Option<Fault>,
    /// The request whose answer is to be lost.
    awaiting: Option<String>,
    hit: bool,
    /// New connections of the node are refused.
    blocked: bool,
    /// Requests seen, and the Node's answers to them.
    requests: Vec<(String, String)>,
    answers: Vec<(String, Value)>,
}

pub struct Relay {
    pub port: u16,
    state: Arc<Mutex<State>>,
    cut: tokio::sync::watch::Sender<u64>,
    task: JoinHandle<()>,
}

impl Drop for Relay {
    fn drop(&mut self) {
        self.task.abort();
    }
}

impl Relay {
    pub async fn start(gateway: u16) -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let state = Arc::new(Mutex::new(State::default()));
        let (cut, _) = tokio::sync::watch::channel(0);
        let (shared, cuts) = (state.clone(), cut.clone());
        let task = tokio::spawn(async move {
            let mut links = JoinSet::new();
            loop {
                tokio::select! {
                    next = listener.accept() => {
                        let (socket, _) = next.unwrap();
                        links.spawn(relay(socket, gateway, shared.clone(), cuts.clone()));
                    }
                    Some(_) = links.join_next(), if !links.is_empty() => {}
                }
            }
        });
        Self {
            port,
            state,
            cut,
            task,
        }
    }

    pub fn arm(&self, fault: Fault) {
        let mut state = self.state.lock().unwrap();
        state.fault = Some(fault);
        state.hit = false;
    }

    /// Wait until the armed fault happened.
    pub async fn hit(&self) {
        let deadline = Instant::now() + Duration::from_secs(30);
        while !self.state.lock().unwrap().hit {
            assert!(Instant::now() < deadline, "the frame never came");
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }

    /// Drop the link and keep the node out until [`Relay::reopen`].
    pub fn block(&self) {
        self.state.lock().unwrap().blocked = true;
        self.cut.send_modify(|n| *n += 1);
    }

    pub fn reopen(&self) {
        self.state.lock().unwrap().blocked = false;
    }

    /// How many requests went to a URL containing `part`.
    pub fn requests(&self, part: &str) -> usize {
        let state = self.state.lock().unwrap();
        state
            .requests
            .iter()
            .filter(|(_, url)| url.contains(part))
            .count()
    }

    /// The Node's answers to requests to a URL containing `part`, forwarded
    /// or not.
    pub fn answers(&self, part: &str) -> Vec<Value> {
        let state = self.state.lock().unwrap();
        state
            .answers
            .iter()
            .filter(|(url, _)| url.contains(part))
            .map(|(_, body)| body.clone())
            .collect()
    }
}

#[allow(clippy::result_large_err)]
async fn relay(
    socket: TcpStream,
    gateway: u16,
    state: Arc<Mutex<State>>,
    cut: tokio::sync::watch::Sender<u64>,
) {
    if state.lock().unwrap().blocked {
        return;
    }
    let mut cuts = cut.subscribe();
    let mut upstream = format!("ws://127.0.0.1:{gateway}/node/connect")
        .into_client_request()
        .unwrap();
    let Ok(node) = accept_hdr_async(socket, |request: &Request, response: Response| {
        for name in ["authorization", "x-pirc-node-id"] {
            upstream
                .headers_mut()
                .insert(name, request.headers().get(name).unwrap().clone());
        }
        Ok(response)
    })
    .await
    else {
        return;
    };
    let Ok((server, _)) = connect_async(upstream).await else {
        return;
    };
    let (mut to_node, mut from_node) = node.split();
    let (mut to_gateway, mut from_gateway) = server.split();
    loop {
        tokio::select! {
            _ = cuts.changed() => return,
            next = from_gateway.next() => {
                let Some(Ok(message)) = next else { return };
                if let Message::Text(text) = &message {
                    let frame: Value = serde_json::from_str(text).unwrap();
                    if frame["type"] == "request" {
                        let url = frame["data"]["url"].as_str().unwrap_or_default().to_owned();
                        let id = frame["requestId"].as_str().unwrap_or_default().to_owned();
                        let mut state = state.lock().unwrap();
                        state.requests.push((id.clone(), url.clone()));
                        match state.fault {
                            Some(Fault::CutOn(part)) if url.contains(part) => {
                                state.fault = None;
                                state.hit = true;
                                return;
                            }
                            Some(Fault::LoseRequest(part)) if url.contains(part) => {
                                state.fault = None;
                                state.hit = true;
                                continue;
                            }
                            Some(Fault::LoseAnswer(part) | Fault::CutAfter(part))
                                if url.contains(part) && state.awaiting.is_none() =>
                            {
                                state.awaiting = Some(id);
                            }
                            _ => {}
                        }
                    }
                }
                if to_node.send(message).await.is_err() { return }
            }
            next = from_node.next() => {
                let Some(Ok(message)) = next else { return };
                if let Message::Text(text) = &message {
                    let frame: Value = serde_json::from_str(text).unwrap();
                    if frame["type"] == "response" {
                        let id = frame["requestId"].as_str().unwrap_or_default();
                        let mut sever = false;
                        let lost = {
                            let mut state = state.lock().unwrap();
                            if let Some((_, url)) =
                                state.requests.iter().find(|(known, _)| known == id).cloned()
                            {
                                state.answers.push((url, frame["data"]["body"].clone()));
                            }
                            let lost = state.awaiting.as_deref() == Some(id);
                            if lost {
                                sever = matches!(state.fault, Some(Fault::CutAfter(_)));
                                state.awaiting = None;
                                state.fault = None;
                                state.hit = true;
                            }
                            lost
                        };
                        if sever { return }
                        if lost { continue }
                    }
                }
                if to_gateway.send(message).await.is_err() { return }
            }
        }
    }
}

/// A gateway, a chat node behind [`Relay`], and one pot with its direct thread.
pub struct World {
    pub cluster: Cluster,
    pub relay: Relay,
    pub api: Api,
    pub pot: String,
    pub thread: String,
}

pub async fn world() -> Option<World> {
    let mut cluster = Cluster::start_with(GatewayOptions {
        chat_node: true,
        without_node: true,
        ..Default::default()
    })
    .await?;
    let relay = Relay::start(cluster.port).await;
    cluster
        .connect_node_via(
            relay.port,
            NodeOptions {
                chat_node: true,
                ..Default::default()
            },
        )
        .await;
    let api = cluster.api();
    let mut world = World {
        cluster,
        relay,
        api,
        pot: String::new(),
        thread: String::new(),
    };
    let created = world
        .post(
            "/api/pots",
            json!({
                "profile": { "name": "Tester", "avatarColor": 2, "personality": "Calm." },
                "work": { "intro": "Tests things", "description": "Answers about tests.",
                          "responsibilities": [{ "title": "Nightly tests" }] },
                "permissions": { "reach": "answer", "observe": [],
                    "dm": { "send": "all", "receive": "all" },
                    "maxConcurrentWorks": 1, "budgetMoneyMonthMicros": 20_000_000,
                    "budgetTokensDay": 5_000_000 },
                "models": { "main": { "provider": "fake", "model": "fake-model" },
                            "thinking": "low" },
                "confirmCombination": true,
            }),
        )
        .await;
    world.pot = created["pot"]["id"].as_str().unwrap().to_owned();
    let thread = world.get(&format!("/api/pots/{}/thread", world.pot)).await;
    world.thread = thread["thread"]["id"].as_str().unwrap().to_owned();
    Some(world)
}

impl World {
    pub async fn get(&self, path: &str) -> Value {
        let read = self.api.send("GET", path, &browser_headers(), None).await;
        assert_eq!(read.status, 200, "GET {path}: {}", read.body);
        read.body
    }

    pub async fn post(&self, path: &str, body: Value) -> Value {
        let posted = self
            .api
            .send("POST", path, &browser_headers(), Some(body))
            .await;
        assert!(
            (200..300).contains(&posted.status),
            "POST {path}: {} {}",
            posted.status,
            posted.body
        );
        posted.body
    }

    pub async fn say(&self, text: &str) {
        self.post(
            &format!("/api/threads/{}/messages", self.thread),
            json!({ "body": text }),
        )
        .await;
    }

    /// `author kind: body` of every message of the direct thread.
    pub async fn messages(&self) -> Vec<String> {
        let page = self
            .get(&format!("/api/threads/{}/messages", self.thread))
            .await;
        page["messages"]
            .as_array()
            .unwrap()
            .iter()
            .map(|m| {
                format!(
                    "{}: {}",
                    m["authorKind"].as_str().unwrap_or_default(),
                    m["body"].as_str().unwrap_or_default()
                )
            })
            .collect()
    }

    pub async fn replies(&self) -> Vec<Value> {
        self.get(&format!("/api/threads/{}/replies", self.thread))
            .await["replies"]
            .as_array()
            .unwrap()
            .clone()
    }

    /// Wait until the stopped reply says that the pot never had the message
    /// (P82). No message about a stop stands in the chat then.
    pub async fn newest_is_not_sent(&self) {
        let deadline = Instant::now() + Duration::from_secs(45);
        loop {
            let replies = self.replies().await;
            let newest = replies.last().expect("a reply");
            if newest["phase"] == "stopped" && newest["notSent"] == true {
                break;
            }
            assert!(
                Instant::now() < deadline,
                "never marked as not sent: {replies:?}\n{}",
                self.cluster.gateway_log()
            );
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
        let messages = self.messages().await;
        assert!(
            !messages.iter().any(|m| m.contains("You stopped")),
            "{messages:?}"
        );
    }

    /// Press Stop on the newest reply.
    pub async fn stop_newest(&self) {
        let reply = self.replies().await.pop().expect("a reply");
        let id = reply["id"].as_str().unwrap();
        self.post(
            &format!("/api/threads/{}/replies/{id}/stop", self.thread),
            json!({ "version": reply["version"] }),
        )
        .await;
    }

    /// The pot's own session.
    pub async fn session_id(&self) -> String {
        let pot = self.get(&format!("/api/pots/{}", self.pot)).await;
        pot["pot"]["sessionId"]
            .as_str()
            .unwrap_or_default()
            .to_owned()
    }

    /// Wait until the pot's own session has run and stopped running.
    pub async fn run_ends(&self) {
        let deadline = Instant::now() + Duration::from_secs(30);
        loop {
            let pot = self.get(&format!("/api/pots/{}", self.pot)).await;
            if let Some(session) = pot["pot"]["sessionId"].as_str() {
                let snapshot = self.get(&format!("/api/sessions/{session}/snapshot")).await;
                if snapshot["run"]["status"] == "succeeded" {
                    return;
                }
            }
            assert!(Instant::now() < deadline, "the run never ended");
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
    }

    /// Wait for a message containing `text`.
    pub async fn sees(&self, text: &str) -> Vec<String> {
        let deadline = Instant::now() + Duration::from_secs(45);
        loop {
            let messages = self.messages().await;
            if messages.iter().any(|m| m.contains(text)) {
                return messages;
            }
            assert!(
                Instant::now() < deadline,
                "no {text:?} in {messages:?}; replies {:?}; {} model requests; delivery asked {} times\n{}",
                self.replies().await,
                self.cluster.llm.requests().len(),
                self.relay.requests("/deliveries/"),
                self.cluster.gateway_log()
            );
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
    }

    /// Kill the Gateway and start it again with the node kept out.
    pub async fn crash_with_the_node_out(&mut self) {
        self.cluster.stop_gateway(true);
        self.relay.block();
        self.cluster.start_gateway_alone().await;
    }
}
