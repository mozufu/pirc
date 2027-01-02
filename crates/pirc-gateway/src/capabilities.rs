//! Client API versioning and the one capability document clients read.
//!
//! Every client names its API version in `X-Pirc-Client: <app>/<version>`
//! (WebSocket upgrades, which browsers cannot give custom headers, use the
//! `client` query parameter instead). A client this Gateway does not speak to
//! gets `426 client_upgrade_required`, before any handler runs. Feature support
//! is read from `GET /api/capabilities`, never inferred from a version string.
use axum::extract::{Extension, State};
use axum::http::{HeaderMap, Uri};
use serde_json::{Map, Value, json};

use crate::app::AppState;
use crate::auth::Identity;
use crate::error::ApiError;

/// The client API this Gateway serves. Raise it when a change needs every
/// client to update; old clients are then refused, not emulated.
pub const API_VERSION: u32 = 2;
pub const HEADER: &str = "x-pirc-client";
pub const QUERY: &str = "client";

/// Paths a client of any version may call: liveness, this document, and
/// the update information, so a client too old for the API can still learn
/// which release to install.
fn exempt(path: &str) -> bool {
    matches!(path, "/api/health" | "/api/capabilities" | "/api/updates")
        || !path.starts_with("/api/")
}

fn parse(value: &str) -> Option<u32> {
    let (app, version) = value.split_once('/')?;
    let app_ok = !app.is_empty()
        && app.len() <= 40
        && app
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.'));
    let version_ok = !version.is_empty()
        && version.len() <= 6
        && !version.starts_with('0')
        && version.bytes().all(|b| b.is_ascii_digit());
    if app_ok && version_ok {
        version.parse().ok()
    } else {
        None
    }
}

fn from_query(uri: &Uri) -> Option<String> {
    uri.query()?.split('&').find_map(|pair| {
        let (key, value) = pair.split_once('=')?;
        (key == QUERY).then(|| value.replace("%2F", "/").replace("%2f", "/"))
    })
}

/// The declared client version: exactly one header, or the query parameter
/// where a browser cannot send a header: a WebSocket upgrade, and a file it
/// saves itself.
fn declared(headers: &HeaderMap, uri: &Uri, websocket: bool) -> Option<u32> {
    let mut values = headers.get_all(HEADER).iter();
    match (values.next(), values.next()) {
        (Some(value), None) => parse(value.to_str().ok()?),
        (None, None) if websocket || crate::files::saves(uri.path()) => parse(&from_query(uri)?),
        _ => None,
    }
}

pub fn require(headers: &HeaderMap, uri: &Uri, websocket: bool) -> Result<(), ApiError> {
    if exempt(uri.path()) || declared(headers, uri, websocket) == Some(API_VERSION) {
        return Ok(());
    }
    Err(ApiError::new(
        426,
        "client_upgrade_required",
        "This version of the app or web page is out of date. Update or reload it to continue.",
    ))
}

pub fn document(app: &AppState, identity: &Identity) -> Value {
    json!({
        "apiVersion": API_VERSION,
        "server": { "version": env!("CARGO_PKG_VERSION") },
        "account": { "user": identity.user },
        // The kinds `/api/hints` takes as flags; a client asks for these only
        // (an older Gateway has no such field, a newer one may list more).
        "hintKinds": crate::sockets::HINT_NAMES,
        "features": features(app),
    })
}

/// Each feature with its version. Two parts, because one `json!` of them all
/// passes the compiler's limit for a macro.
fn features(app: &AppState) -> Map<String, Value> {
    let mut all = Map::new();
    for part in [
        json!({
            "firstSend": {
                "supported": true,
                "enabled": true,
                "version": 2,
                "attachmentRetentionDays": crate::conversation_submissions::ATTACHMENT_RETENTION_DAYS,
            },
            // Version 2: `profile.appearance` (pots/appearance.rs).
            "pots": {
                "supported": true,
                "enabled": true,
                "version": 2,
            },
            // Version 1: a pot, a group and the user may have any colour
            // (`appearance.customColor`, `avatarCustomColor`, `#RRGGBB`)
            // beside the nearest given one.
            "customColors": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: `profile.answerLength` of a pot, `short`, `normal` or
            // `detailed` (pots/store.rs).
            "potAnswerLength": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: both of a pot's limits may be `null`, saved with
            // `confirmNoLimits` (pots/store.rs).
            "potNoLimits": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: `GET /api/threads/{id}/replies`, the stop of a direct
            // thread's reply and the `thread_replies_changed` hint
            // (pots/replies.rs).
            "threadReplies": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: a reply that waits says why (`waiting`) or that its
            // delivery is being checked (`checking`), and a
            // waiting message can be taken back with
            // `POST /api/threads/{id}/messages/{message}/take-back`.
            "messageTakeBack": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: the user's message in the direct thread a pot is
            // answering in goes into that reply, and its own reply says so
            // (`joined`) or that the pot works elsewhere (`busyElsewhere`).
            "messageJoinsReply": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: a stop also meets the user's messages that wait in the
            // thread. They are not sent: their replies are `stopped`, say
            // `notSent`, stay listed and can be taken back.
            "messageNotSent": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: a message of `GET /api/threads/{id}/messages` (and
            // of a pot's `sent` view) carries `handovers`, the confirmed
            // handovers made from it, when there are any
            // (pots/handover.rs, `Summary`).
            "messageHandovers": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: a message with `cut` holds the first part of a longer
            // answer, and `GET /api/threads/{id}/messages/{messageId}/full`
            // has all of it (pots/threads.rs, `full_body`).
            "messageFullText": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: `POST /api/pots` and `POST /api/threads` take
            // `creationId`, a form's own ID, and answer with what that ID
            // already made (pots/creations.rs).
            "potCreationId": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: the owner's command domains
            // (`/api/pots/settings/command-domains`, pots/command_domains.rs).
            "potCommandDomains": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: a project's declared checks
            // (`/api/workspaces/{id}/checks`), the rounds of a run
            // (`/api/sessions/{id}/checks`, `POST` to check again),
            // `run.verification` of a snapshot and the `run_checks_changed` hint
            // (run_checks.rs). A host that cannot run them shows as `unknown`
            // with the reason `host_unsupported`, never as verified.
            "runChecks": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: the ChatGPT/Codex account takes a reply detail
            // (`PUT /api/providers/oauth:openai-codex`), shown as
            // `textVerbosity` in its entry of `GET /api/providers`.
            "replyDetail": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: `GET /api/usage` takes a fixed offset (`+08:00`) as
            // `tz`, beside an IANA zone name.
            "usageZoneOffset": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: `POST` and `PUT` of a provider take a `cost`
            // (input, output, cacheRead, cacheWrite in US dollars per million
            // tokens, or `null`) on each model, and `GET /api/providers`
            // gives the saved ones back.
            "providerModelPrices": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: `POST` and `PUT` of a provider and the model list
            // request take `noEndEvent`, for a server whose streams never
            // send their end event; the provider's entry of
            // `GET /api/providers` says it.
            "providerNoEndEvent": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: `oauth:openai-codex` signs in with ChatGPT.
            // `POST /api/provider-auth/sessions` takes `newAccount`, a failed
            // session says why in `errorCode`, the account's entry of
            // `GET /api/providers` has `officialSignIn`, `legacySignIn`,
            // `signInEnded` and `registered`, and a sign-out that OpenAI did
            // not confirm answers `revocationUnconfirmed`.
            "chatgptSignIn": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: `GET /api/pending-proposals`, the confirmations the
            // Gateway itself asks for that wait in any of the user's chats,
            // and the `proposals_changed` hint (proposals.rs).
            "pendingProposals": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: the language agents ask questions in
            // (`GET|PUT /api/agent-preferences`). Version 2 adds
            // `compactionPercent` there, and a `PUT` may hold either field.
            // Version 3: `replyLanguage` in place of `questionLanguage`, each
            // user's own, with `appLanguage`.
            "agentPreferences": {
                "supported": true,
                "enabled": true,
                "version": 3,
            },
            // Version 1: a snapshot can say `transcriptMissing`, and
            // `POST /api/sessions/{id}/transcript` goes on without it. A node
            // before the feature never says it, so nothing is offered there.
            "transcriptRecovery": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: `/api/events` takes `outputAppends=1` and then sends a
            // running command's update with `partialResult.appended`
            // (`{from, text}`) in place of its `content` (sockets.rs).
            "outputAppends": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: a prepared recovery copy is removed with
            // `POST .../recoveries/{job}/release` (checkpoints.rs). A node
            // before it answers that there is no such route.
            "checkpointRelease": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: the notes of each repository (`/api/memory/projects`
            // and `.../{node}/{key}` with `forget`, `clear` and `restore`).
            "projectMemory": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
        }),
        json!({
            "environmentSwitching": {
                "supported": true,
                "enabled": app.config.environment_switching,
                "version": 1,
            },
            // Version 1: the switch "Run Claude Code" (`GET|PUT
            // /api/claude-code`, `enabled` here), each node's state
            // (`GET /api/claude-code/nodes/{nodeId}`) and the reference
            // `claude-code/default` for a new Work conversation.
            "claudeCode": {
                "supported": true,
                "enabled": crate::claude_code::enabled(&app.config.state_dir),
                "version": 1,
            },
            // Version 1: the switch "Run Antigravity" (`GET|PUT
            // /api/antigravity`, `enabled` here), each node's state
            // (`GET /api/antigravity/nodes/{nodeId}`) and the reference
            // `antigravity/default` for a new Work conversation.
            "antigravity": {
                "supported": true,
                "enabled": crate::antigravity::enabled(&app.config.state_dir),
                "version": 1,
            },
            // `GET /api/updates` (plans/updates.md step 1).
            "updates": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: `GET /api/nodes?includeOffline=1` also lists the
            // nodes that went offline since the Gateway started, with
            // `online: false` (P77).
            "offlineNodes": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: `GET`/`POST /api/nodes/{nodeId}/folders` and
            // `createFolder` in `POST /api/workspaces` (P90). A node before
            // it answers `folders_unsupported`.
            "hostFolders": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: files of Work over 10 MiB travel in pieces, and any
            // file, or a folder as a zip, can be saved (P91, files.rs). A node
            // before it answers `large_files_unsupported`.
            "largeFiles": {
                "supported": true,
                "enabled": true,
                "version": 1,
                "maxBytes": app.config.file_max_bytes,
                "pieceBytes": pirc_protocol::FILE_PIECE_BYTES,
                "folderMaxBytes": pirc_protocol::FOLDER_MAX_BYTES,
            },
            // Version 1: messages of Chat with files (P91, chat_files.rs):
            // `fileIds` in `POST /api/threads/{id}/messages`, `files` and
            // `onlyFiles` of a message.
            "chatFiles": {
                "supported": true,
                "enabled": true,
                "version": 1,
                "maxBytes": app.config.file_max_bytes,
                "pieceBytes": pirc_protocol::FILE_PIECE_BYTES,
                "maxFiles": crate::chat_files::MAX_FILES,
            },
            // Version 1: every file sent in Chat, and in Work on each host,
            // for a page in Settings (P91, chat_files/list.rs), and how much
            // those of Chat may take (chat_files/space.rs).
            "filesPage": {
                "supported": true,
                "enabled": true,
                "version": 1,
                "minBytes": crate::chat_files::space::MIN_BYTES,
                "maxBytes": crate::chat_files::space::MAX_BYTES,
            },
            // Version 1: a workspace with `standalone: true` per node, whose
            // conversations each have a folder of their own; `GET`/`PUT
            // /api/nodes/{nodeId}/standalone-work` and `POST
            // /api/sessions/{id}/work-folder` (P90). A node before it has no
            // such workspace.
            "standaloneWork": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: `DELETE /api/workspaces/{id}` also frees the place on
            // its host, says what still runs (`workspace_*_running`,
            // `workspace_changing`, `workspace_configured`), and answers 202
            // `{ "waiting": true }` when the host is away; `waitingRemovals`
            // of `GET /api/nodes` counts those.
            "workspaceRemoval": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: what the user deletes can be brought back for 30
            // days: `GET`/`DELETE /api/trash`, `DELETE
            // /api/trash/{kind}/{id}`, `POST .../restore`, `folder=remove` on
            // `DELETE /api/sessions/{id}`, and `GET
            // /api/activity?includeDeletions=1` (P86).
            "trash": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: `GET /api/activity?includeUpdates=1` also lists the
            // entries about finished and undone updates, of kind `update`.
            "updateActivity": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: the `remove_queued` command, and `notSent` in a
            // session snapshot and the `not_sent_update` event, for
            // messages that waited when their agent went away (P82).
            "queueActions": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // Version 1: `keepalive=1` on a client socket makes the Gateway
            // send `{"type":"keepalive"}` with each ping (sockets.rs).
            "socketKeepalive": {
                "supported": true,
                "enabled": true,
                "version": 1,
            },
            // `/api/updates/plan` (plans/updates.md step 6a): enabled when the
            // Gateway is configured with an updater's control socket.
            "updatePlan": {
                "supported": true,
                "enabled": app.config.updater_socket.is_some(),
                "version": 1,
            },
            // `clientAddress`: whether the Gateway is told the address a
            // pairing request comes from (`PIRC_CLIENT_ADDRESS_HEADER`).
            // Absent from an older Gateway, which says nothing either way.
            "pairing": {
                "supported": true,
                "enabled": true,
                "version": 1,
                "clientAddress": app.config.auth.client_address_header.is_some(),
            },
        }),
    ] {
        if let Value::Object(part) = part {
            all.extend(part);
        }
    }
    all
}

pub async fn get(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
) -> axum::Json<Value> {
    axum::Json(document(&app, &identity))
}

#[cfg(test)]
mod tests;
