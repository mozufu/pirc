# Gateway and node: API and configuration reference

The native Rust servers live in `crates/`; this document is their client API and configuration reference. Two executables implement three roles:

- **`pirc-gateway`** (`crates/pirc-gateway/`) is the only thing browsers talk to. It authenticates them, indexes sessions and control leases in SQLite, buffers each session's events, and routes every session request to the node that owns it. It never runs agents, shells, or workspace inspection itself, and never learns real workspace paths.
- **`pirc-node`** (`crates/pirc-node/`) runs on each machine that has workspaces. It connects _out_ to the gateway over one WebSocket and owns everything local: the `pirc-node agent` subprocesses (JSONL RPC on stdin/stdout), side-panel shells and Git/file inspection, uploads, and the session JSONL files and SQLite metadata. It does not listen on any port.
- **`pirc-node chat`** uses the same node/agent implementation but hosts only pots, not repository workspaces. It connects outbound to the gateway just like a coding node.

A single-machine setup runs the gateway and a coding node (plus an optional chat node) on the same host; the node then reaches the gateway at `ws://127.0.0.1:<port>`.

`crates/pirc-protocol/src/lib.rs` describes the gateway↔node link. Both sides announce `NODE_PROTOCOL_VERSION`; on a mismatch the gateway closes the link with code 4426, so upgrade the gateway and nodes together.

An agent reaches the gateway only through its node (`gateway_request` on the agent's stdout, `agent_request` on the link). The node names the session, so an agent can only act as its own session, and the gateway runs only the allowlisted operations in `crates/pirc-gateway/src/agent_ops.rs`, for sessions of that node whose owner is still in `PIRC_ALLOWED_USERS`. Every request gets one answer: the gateway's, `gateway_offline`, or `gateway_timeout` after 30 s.

The Nix gateway package carries the Web UI; the node package carries native sandbox/CDP drivers, not the Web UI. No JS runtime or srt/Playwright package is shipped. The split does not provide privacy isolation between processes sharing an OS account. See [migration guidance](../deploy/upgrades.md).

## Security model

The gateway must listen only behind a trusted authenticated proxy. It accepts the configured identity header **only** when the TCP peer address exactly matches `PIRC_TRUSTED_PROXIES`, then checks that identity against `PIRC_ALLOWED_USERS`. Host and Origin comparisons are exact allowlist matches; mutating HTTP requests and every WebSocket upgrade with forward auth require an Origin.

Native clients (the Android app) authenticate with a **device token** instead of forward auth. See [Device tokens](#device-tokens).

Nodes authenticate to `/node/connect` with a per-node secret (`PIRC_NODE_TOKENS` on the gateway, `PIRC_NODE_TOKEN` on the node). That path must bypass the browser forward-auth, and the proxy must never hand node tokens to browsers. Each node checks the user of every relayed request against its own `PIRC_ALLOWED_USERS`, and sessions are visible only to the user who created them. Agents and side-panel shells that a node starts do not inherit `PIRC_NODE_TOKEN` (or any `PIRC_*SECRET*` variable). This keeps the token out of their output; it is not isolation, since they still run as the node's account, which can read the token file.

Model credentials (API keys, subscription OAuth tokens) stay on the gateway, which runs every model request. A node forwards its agents' requests over its link and receives only streamed results and a secret-free model catalog. Agents reach the node through a Unix socket in the node's state directory (mode 0600, a separate random capability for each runner epoch), not a TCP port. Backend settings and logins are in `$PIRC_STATE_DIR/backends/settings.json` (0600); this is file-permission protection for a single-user deployment, not isolation from processes running as the same account.

The workspace registry is an execution allowlist. Agents always run inside the native OS sandbox; a node unable to sandbox starts no agents (see "Agent sandbox" in the top-level README); side-panel shells, which you drive yourself, keep the Unix permissions of the node's account. Do not run a node as root or expose the gateway directly to an untrusted network.

## Setup

Development setup follows; production deployment (service managers, reverse proxy, NixOS, macOS nodes, upgrades, backups) is in [`docs/deploy/`](../deploy/README.md).

```sh
# From the repository root; inject environment from .env.example.
# Rust does not auto-load .env. Each role needs its own environment and fresh state.
bun install --frozen-lockfile
bun run build
bun run check
./target/release/pirc-gateway
./target/release/pirc-node chat # separate chat environment/state
./target/release/pirc-node      # separate coding-node environment/state
```

### Gateway

Set `PIRC_HOST`/`PIRC_PORT`, `PIRC_STATE_DIR`, the browser checks (`PIRC_TRUSTED_PROXIES`, `PIRC_IDENTITY_HEADER`, `PIRC_ALLOWED_USERS`, `PIRC_ALLOWED_ORIGINS`, `PIRC_ALLOWED_HOSTS`), and `PIRC_NODE_TOKENS`: a JSON object mapping each node ID to a **different random secret of at least 32 characters**. Model backends are configured here: in the web **Settings** (API-key/custom endpoints and subscription logins) and in `models.json` (`PIRC_MODELS_FILE`, default `$PIRC_CONFIG_DIR/models.json`); `SIGHUP` reloads the file. The gateway runs all inference, so endpoints must be reachable from it (see the root README's Agent section). Node settings such as `PIRC_WORKSPACES` or `PIRC_NODE_ID` are refused at startup.

### OpenCode Zen and Go

OpenCode serves each wire API under its own base URL. Pick the one for the API your model requires ([model list](https://opencode.ai/v2/docs/console/models/), [Go](https://opencode.ai/v2/docs/console/go/#where-can-i-use-it)):

| API                          | Zen (pay as you go)                       | Go (subscription)                            |
| ---------------------------- | ----------------------------------------- | -------------------------------------------- |
| Chat Completions / Responses | `https://opencode.ai/inference/openai/v1` | `https://opencode.ai/inference/go/openai/v1` |
| Anthropic Messages           | `https://opencode.ai/inference/anthropic` | `https://opencode.ai/inference/go/anthropic` |

The legacy `https://opencode.ai/zen/v1` and `https://opencode.ai/zen/go/v1` base URLs keep working. Requests to `opencode.ai/inference/...` or `opencode.ai/zen/...` automatically include a stable per-conversation `x-opencode-session` and `User-Agent: pirc/<product-version>` across all transports. For a custom proxy URL, enable **OpenCode compatibility** in the backend editor, or set `"opencodeGo": true` on the provider in `models.json` (the key keeps its original name and covers Zen too). Your proxy must preserve these headers. No manual session header or API key replacement is needed. **Fetch models from endpoint** reads the plan's shared list (`/inference/v1/models` or `/inference/go/v1/models`) for any of these base URLs.

### Device tokens

A browser with forward auth pairs a phone in **Settings → Devices → Phones**. The gateway generates `pirc_dev_` plus 32 random bytes in base64url, shows it once as a `pirc://pair?url=<origin>&token=<token>` QR code and link, and stores only its SHA-256 hash. The app sends `Authorization: Bearer pirc_dev_…`.

- The TCP peer must still be a trusted proxy, and `Host` must still be allowed. An `Origin` is optional for bearer requests because nothing is sent ambiently; if one is sent, it must be allowed.
- A device-shaped bearer header never falls back to forward auth. A request carrying both a device token and the identity header is refused, so a misrouted proxy fails closed. Other `Authorization` schemes are ignored and forward auth applies.
- The token owner must still be in `PIRC_ALLOWED_USERS`. Device tokens cannot reach `/api/devices*`, `/api/providers*`, or `/api/provider-auth/*`; otherwise they act as the user, including files and terminals on every node.
- A token dies after `PIRC_DEVICE_TOKEN_IDLE_DAYS` (default 7) without use, `PIRC_DEVICE_TOKEN_MAX_DAYS` (default 30) after pairing whatever its use, or on revocation. Its open WebSockets close with `4401` on revocation, and within a minute of expiry. At most 10 phones can be paired at once.

The proxy must route bearer requests to the gateway **without** forward auth and must strip the identity header from them, just like `/node/connect`. With Traefik, add a router above the forward-auth one:

```yaml
http:
  routers:
    pirc-device:
      rule: Host(`pirc.example`) && PathPrefix(`/api/`) && HeaderRegexp(`Authorization`, `^Bearer pirc_dev_`)
      priority: 100 # above the Authelia router for /api/
      service: pirc-api
      middlewares: [pirc-strip-identity]
  middlewares:
    pirc-strip-identity:
      headers:
        customRequestHeaders:
          X-Pirc-User: '' # your PIRC_IDENTITY_HEADER; an empty value removes it
```

On Traefik v2 the matcher is `HeadersRegexp`. The NixOS module does the equivalent for nginx with `services.pirc.nginx.deviceTokens = true`: its forward-auth subrequest returns success without an identity for device-token requests, so nginx drops the identity header and the gateway checks the token.

#### Pairing v2

In pairing v2 the app asks first. It keeps a random verifier and sends only its SHA-256 (the challenge). A browser approves the request, and the app then claims its token. The token is the same `pirc_dev_` token as above, with the same limits.

1. The app sends `POST /api/pairing/requests` with `{ deviceName, platform, challenge }`. `deviceName` is 1 to 100 UTF-16 units after trimming, as in v1, and may hold no control or format characters (such as bidi overrides or zero-width characters). `challenge` is 64 lowercase hex characters; `platform` is 1 to 20 lowercase letters, digits or `-`. The answer is `201 { id, expiresAt, serverNow, approvePath }`. `approvePath` is `/?pair=<id>`, the page where a browser approves (a route of the `apps/app` Web build).
2. A browser user reads `GET /api/pairing/approvals/:id` (`{ id, status, expiresAt, serverNow, deviceName, platform, pairing: { idleDays, maxDays } }`) and sends `POST /api/pairing/approvals/:id/approve` or `…/deny`. Both answer with the same view. Approving binds the request to that user and adds a 6-digit `code`; only the browser shows it. Denying binds the request too and answers with `status: "denied"` and no code. After the decision only that user sees the request; the code stays readable to them while the app can still claim. A request that was already decided is `409`; an unknown one is `404`.
3. The app sends `POST /api/pairing/requests/:id/claim` with `{ verifier, code? }`. While the request waits, or once it is approved but no code was sent, the answer is `202 { status: "pending" | "approved", expiresAt, serverNow }`. With the right verifier and code it is `200 { device, token }`, shown this once. `device` is the record `GET /api/device` returns.

Rules:

- A request lives 10 minutes. At most 20 requests are open at one time; one more is refused with `429`. Anyone who can reach these routes can keep 20 requests open and so delay pairing; the owner then waits up to 10 minutes or pairs with v1.
- The approval routes accept only a browser identity. No identity is `401`; a device token is `403`.
- A wrong verifier is `403` and costs nothing. A wrong code is `403 invalid_code` with `details.attemptsLeft`. The fifth wrong code ends the request. A denied, expired, ended or claimed request is `410 pairing_ended` for 10 minutes after it ended; after that the Gateway forgets it and answers `404`. Attempts are counted under one lock, so parallel claims get no more than five tries.
- The verifier hash and the code are compared in constant time. Requests live in memory only; a restart ends them.
- When the account already has 10 phones, the claim is `409` and the request stays approved.
- Every `/api/pairing/*` answer is `Cache-Control: no-store` and `Referrer-Policy: no-referrer`.
- `POST /api/pairing/requests` and `POST /api/pairing/requests/:id/claim` need no identity. They still need a trusted proxy peer, the proxy secret when it is set, an allowed `Host`, and an allowed `Origin` when one is sent. A forward-auth identity header is ignored. Their JSON body may be at most 4 KiB.
- The app must send **no `Authorization` header** on these two routes. A request with a bearer token (a device token or any other) is refused with `401 bearer_not_allowed`. The proxy sends device-bearer requests past forward auth (the `pirc-device` router above, or nginx `deviceTokens`), so without this rule a made-up `Bearer pirc_dev_…` would reach them from anywhere. Without the header, the request goes through forward auth like every other route. Until the approval page is served (M11), keep them behind forward auth.

#### Token rotation

`POST /api/device/rotate` (a device token only; a browser is `403`) returns `{ device, token }`, where `device` is the record `GET /api/device` returns, for the same device record: the same ID, name and push targets. It starts new idle and maximum windows. The old token keeps working until the new one is first used or 5 minutes pass, whichever comes first, so a lost answer does not leave the phone without a token. Asking again with the old token in those 5 minutes replaces the token that was never received and does not extend the 5 minutes. When the old token stops working, the WebSockets it opened close. Rotation never adds or extends a management grant or capability. The answer is `Cache-Control: no-store`.

### Node

Set `PIRC_NODE_ID`, its matching `PIRC_NODE_TOKEN`, `PIRC_DAEMON_URL`, `PIRC_ALLOWED_USERS`, the machine's own `PIRC_STATE_DIR`, optionally `PIRC_WORKSPACES`, and the node-local agent config (`PIRC_CONFIG_DIR`, default `~/.config/.pirc`; limits, features, hooks, and the system prompt, but no providers).

Run `pirc-node chat` (NixOS: `services.pirc.chat = true` selects this executable for the local runner) to host pots. The node keeps the `pots` workspace under `$PIRC_STATE_DIR/chat/pots/`, with each pot session in its own private directory. The chat node hosts pots only: `PIRC_WORKSPACES` must be empty there (start-up fails otherwise) and the web cannot add directory workspaces to it, so keep repositories on other nodes. Run one chat node, on an always-on machine. See [Pots](../guides/pots.md).

The assistant's user memory lives on the gateway, per user (SQLite, `crates/pirc-gateway/src/memory.rs`). **USER** entries say who you are and what you want; they change only when you approve what a full-assistant mode proposes, which must quote your own words. **MEMORY** notes are the assistant's own, written directly. Review, approve, restore and forget them in the web app under **Settings → Memory**, which device tokens can reach too. Budgets are in characters: `PIRC_MEMORY_USER_CHARS` (default 2000) and `PIRC_MEMORY_NOTE_CHARS` (default 8000). Forgetting erases an entry, its history and the proposals that carried it, and refuses the same text afterwards.

The assistant can also search what coding sessions noted in every repository (workspace memory). Each node mirrors the ledgers in `PIRC_WORKSPACE_MEMORY_DIR` (default `$PIRC_STATE_DIR/workspace-memory`, which its agents use too) to the gateway every `PIRC_MEMORY_MIRROR_MS` (default 30 s), without paths: an item names the session that wrote it, and only that session's owner can find it. Recalling a note asks its node, which reads the session that wrote it; with the node offline, the answer is the gateway's copy.
Each runner's inference capability is bound on the Node to its private session,
workspace, runner epoch and mode snapshot. `GET /models` returns only the caller's
capability; there is no shared Node bearer fallback. Before enqueueing each model
request, the Node checks the current environment and durable transition fence.
Runner exit retires its capability. Transition acceptance retires that session's
capabilities and cancels its active inference streams without canceling another
session's streams. An old agent's request `sessionId` remains a model-cache label,
not the authority used for these checks. Restart creates fresh capabilities.

Canceling inference does not undo provider processing already started or bytes
already delivered to a client. It does not revoke OS children, open descriptors,
other host-side effects or replace the sandbox. The transition receipt therefore
still reports incomplete revocation and target installation until those remaining
stages are implemented.

A node gets the model catalog from the gateway when it registers and sends every model request back over the link, so its agents cannot call a model while it is disconnected (they report `Gateway inference is unavailable`). Provider keys never reach nodes; a leaked node token still allows using the gateway's models. The link must use `wss://` unless the gateway is on loopback; only local development should set `PIRC_ALLOW_INSECURE_NODE_TRANSPORT=true`.

Each chat/coding node runs its own executable with the internal `agent` subcommand for each session; agents run each `ptc` script in an embedded QuickJS interpreter inside a `ptc-guest` child process of the same executable. OAuth flows run as cancellable tasks inside the gateway; there is no `oauth-worker` subcommand. To use a different agent executable, set `PIRC_AGENT_COMMAND` (and optionally `PIRC_AGENT_ARGS` as a JSON array). `PIRC_TERMINALS=false` disables side-panel shells; the shell comes from `PIRC_TERMINAL_SHELL` or `$SHELL`.

### Workspaces

`PIRC_WORKSPACES` is a JSON array of `{id, path, displayName?, defaults?}` and may be empty. From the web, `POST /api/workspaces` with `{ "nodeId": "m5pro", "path": "~/projects/example", "displayName": "Example" }` adds one to an online node. The directory must already exist inside that node account's home; its resolved real path must stay inside the home (symlink escapes, system paths, and directory creation are refused). The node persists the workspace and advertises it again after reconnecting. The gateway lists it as `<nodeId>:<workspaceId>` and assigns each new session permanently to its node.

### Node failure

A disconnected node makes its sessions answer `503` and stops new commands. A command whose acknowledgement was lost becomes `outcome_unknown` and **is never retried automatically**. Open terminal streams close with `1012`. On reconnect the event epoch increments, so clients fetch a new snapshot.

**Current limitations:** no cross-device session migration, and node secrets and state directories need an external secret manager and backup policy. If the gateway loses a session-create acknowledgement while the node persisted the session, that session is orphaned on the node; inspect the node's database before creating a replacement.

## API

Every session route is answered by the node that owns the session; the gateway checks ownership and the control lease first.

- `GET /api/health` (liveness only)
- `GET /api/capabilities`: the client API version, the server version, the signed-in account and each feature as `{ supported, enabled, version }` (see [Client version](#client-version))
- `GET|POST /api/pots`, `GET|PATCH /api/pots/:id`, `POST /api/pots/:id/{pause,resume,restore}` (each with `{ revision }`), `GET|PATCH /api/pots/settings`: named pots and the owner's pot limits, including the loop guard's depth, fan-out, no-progress and rate thresholds ([plans/pots.md](../../plans/pots.md)); `/api/events?…&pots=1` adds `pots_changed` hints
- A pot's capability combination (plans/security.md, Step 5): every pot that `GET|POST /api/pots`, `GET|PATCH /api/pots/:id` and the pause, resume, restore and reset routes answer carries `combination: { externalReading, sensitiveAccess, effectOrOutbound, unattended, needsConfirmation, confirmed }`. The Gateway computes it in one place (`crates/pirc-gateway/src/pots/combination.rs`, which lists the settings and tools behind each leg; tools follow the effect table, and a tool the table does not know counts toward every leg; `write` and `edit` count as effects because the table classes them so, although a pot's own writes stay in its per-session directory) from the pot's settings and the pot mode's tools; the client does not compute it. `needsConfirmation` is true when the pot holds all three legs of the Rule of Two (external reading, sensitive access, effect or outbound) and acts unattended (autonomy reviews on, or an observe scope). With the pot mode as it ships, every pot holds the three legs, so `needsConfirmation` follows the unattended setting. `POST /api/pots`, and a `PATCH` that includes `permissions`, `autonomy` or `trust`, then need `confirmCombination: true` in the body; without it the request is refused with `409 combination_unconfirmed` and the combination in `details.combination`, and nothing is saved. The other refusals come first: a stale revision, an archived pot, invalid input, unknown peers or locations, and the pot limit. There is no separate preview route: the apps show the warning from this refusal, or from a pot whose `needsConfirmation` is true. Such a save stores the revision it made as the confirmation in the same transaction, or clears the confirmation when none is needed; a `PATCH` of only `profile`, `work` or `models`, and the other changes that move the revision, keep it. `confirmed` is true when `needsConfirmation` is true and a confirmation is stored (a pot made before this step has none). Unattended follows the plan's definition: reminders and schedules a pot made, and messages from other pots, do not count. Under it, a pot's own `set_autonomy` (`pot.autonomy.set`) is the only change a pot makes that can make it unattended. It is refused with `409 combination_unconfirmed`, before the trust gate, when it leaves reviews on, the result needs confirmation and no confirmation is stored; the message tells the pot to ask the user to confirm in its settings (or, when its reviews are off, to turn them on there and confirm), and turning reviews off always goes through. The confirmation changes nothing else: the trust gate still decides every call
- `GET|PUT /api/pots/settings/reader-model`: the owner's reader model (Settings → Pots → Reader model), one model for every pot's `web_read` digests, with its own `revision`. Both answer `{ readerModel: { provider, model } | null, effective: { provider, model } | null, revision }`: `readerModel` is the owner's choice (`null`: the default), `effective` the model the reader uses now (`null`: none is usable). The default is the cheapest configured model by its catalog price (input plus output, ties by provider and model id), else the configured default model. `PUT` takes `{ readerModel: { provider, model } | null, revision }`; the model must be one the Gateway serves (`400 unknown_model`), and a stale `revision` is `409 revision_conflict`. A chosen model that is no longer configured is not replaced by another: `web_read` without `raw` is then refused with `reader_unavailable` before the page is fetched. The reader gets only the page's text and links and the pot's question, no tools, no pot memory or prompt and no session messages; its call is charged to the pot and its causal root with purpose `reader`, and its digest is validated (plans/security.md, Step 3b)
- `GET /api/pots/:id/thread` (the direct thread, made on first use), `GET|POST /api/threads` (list; create a group `{ name, hostPotId, memberPotIds, avatarColor?, avatarImage?, projectId? }`), `GET /api/threads/:id`, `GET|POST /api/threads/:id/messages` (`?before=<seq>` pages back 50; post `{ body, mentions?, all? }`, answered with the pots it woke): conversations with and between pots. A user message wakes the direct thread's pot, or in a group the host, the mentioned members, or everyone with `all`; pots' messages to each other are read-only to the user. A system message may carry a `card` the client shows as a decision or work card: `{ kind: "model_approval", approvalId }`, `{ kind: "budget_request", requestId }`, `{ kind: "work", workId, sessionId }` or `{ kind: "loop_guard", rootId }`; the item's own route (`GET /api/model-approvals/:id`, `GET /api/budget-requests/:id`, `GET /api/pot-works/:id`, `GET /api/causal-roots/:id`) has its current state. Cards appear in the thread of the wake the pot was handling, otherwise in its direct thread. `/api/events?…&threads=1` adds `threads_changed` hints
- `GET /api/model-approvals?state=pending` (the owner's approvals, newest first), `POST /api/model-approvals/:id/answer` with `{ answer: "deny" | "allow_once", reason? }` (`reason` only with `deny`; a reason is posted as a system message in the pot's direct thread, and every answer wakes the pot): a pot's request to start work with an `ask` model; `allow_once` is consumed by exactly one start. `/api/events?…&approvals=1` adds `approvals_changed` hints
- `GET /api/causal-roots/:id`, `POST /api/causal-roots/:id/resume`, `POST /api/causal-roots/:id/stop`: the causal root behind one user message, observed event, review or reminder — its origin, depth and fan-out limits, money and token budget with spent and reserved, state (`active`, `suspended`, `stopped`) and the wakes and messages since its last progress. Every wake, pot message, work start and model request it causes inherits the root and depth; work can never reset its accounting. A wake past the depth limit, or past the fan-out of the wake that caused it, is not queued: the message is still stored and the thread gets a system notice. The loop guard counts wakes, messages and repeated structured purposes since the backend last saw progress (a work run finishing, a message in a direct or group thread, an answered decision, a noted observation); past the owner's thresholds it suspends the root, which then delivers nothing and posts one `loop_guard` card in the thread where the root started (or the pot's direct thread). Rate ceilings delay delivery first and suspend only when sustained. Only the user's `resume` lifts a suspension; `stop` fails the root's queued wakes and cannot be undone. `/api/events?…&causalRoots=1` adds `causal_roots_changed` hints
- `GET /api/activity?potId&kind=a,b&since&until&before&limit` (newest first, 50 per page, `nextBefore` for the next page; rows keep the pot's name after it is deleted and expire after the owner's `activityRetentionDays`, default 90): what pots did. `GET /api/pots/:id/view?before`: a pot's point of view, read only (the threads it is in and the messages it sent). `/api/events?…&activity=1` adds `activity_changed` hints
- `GET /api/pot-works?potId` (work sessions pots opened and coordinate, newest first), `POST /api/pot-works/:id/take-over` (the user takes the work; the pot is woken with a handover notice and can no longer send into it). Pots open work with `pot.work.open` in one of their `write` work locations, with one of their work models (an `ask` model needs an allow-once approval, consumed by that start); instructions arrive as `pot-instruction` messages and are delivered at most once (an unconfirmed one is `uncertain`, never re-sent)
- `GET /api/observation-notifications?state=open|read` (newest first; each with its event's source and condition, the lead pot that told the user or none when merged, and every attached pot note), `POST /api/observation-notifications/:id/read`: what pots noticed on the sources they observe (sessions, workspaces, projects, schedules, calendar). An event is told to the user once, by the lead pot of the source or as one merged notification; it also goes out as a push. `/api/hints?notifications=1` adds `notifications_changed` hints. A pot that opens work for an event (`work_open` with `eventId`) claims that purpose; another pot is told who handles it
- `GET /api/pots/:id/held` (what a pot holds: responsibilities, pending reminders, works it coordinates, groups it hosts), `POST /api/handovers` with `{ fromPotId, to: { kind: "pot", potId } | { kind: "user" }, items?: [{ kind, ref }], reason? }`, `GET /api/handovers?state=proposed|applied|rejected`, `GET /api/handovers/:id`, `POST /api/handovers/:id/confirm` with `{ revision }`, `POST /api/handovers/:id/reject`: moving a pot's items. Each item has a fit (`ok`, `narrowed`, `stop`, with a reason) checked again when confirmed; nothing grants permissions. Pots propose with `handover_propose` (a `handover` card); a pot cannot hand an item to a pot that held it within the owner's cooldown
- `GET /api/pots/:id/memory` (the pot's own notes, oldest first, and its size budget: `{ notes, budget: 20000 }`), `PUT /api/pots/:id/memory/:entryId`, `POST /api/pots/:id/memory/:entryId/promote`, `DELETE /api/pots/:id/memory/:entryId`: a pot's memory (plans/security.md, Step 4). Each note is `{ id, content, revision, createdAt, updatedAt, writtenAt, trust: "clean" | "external", origin, wakeId, promoted }`: `trust` is the lowest trust of the runs that wrote it, `origin` the typed origin of the run that last wrote it (`user`, `pot`, `event`, `self`, `system`, or `unknown` for a note written before origins were kept) `wakeId` that run's wake (`null` when none was in flight) and `writtenAt` when the pot last wrote it (ms; the user's edit or promotion does not change it). `origin` describes the run, not who wrote the text. `PUT` takes `{ content, baseRevision }` and answers `{ note }`: the user's edit makes a new revision and keeps the note's trust, origin, `wakeId` and `writtenAt`, and a promoted note stays promoted. `POST …/promote` takes `{ promoted, baseRevision }` and answers `{ note }`; only this route promotes a note, and promotion does not change its provenance. `DELETE` takes an optional `?baseRevision=N` and answers `204`. A stale `baseRevision` is `409 revision_conflict`; an unknown note is `404 not_found`; empty content, more than 2000 characters, an edit over the budget or a bad body is `400 invalid_input`. Pots write notes with `memory_note` and read them as data with `memory_search`, whose results show each note's trust, origin and the date the pot wrote it. Only notes the user promoted are in the pot's system prompt, as data with their provenance, oldest first; a promotion covers the revision the user saw, so the pot's own later change of the note ends it. A promoted note written in an external context makes the pot's context external, and no note counts as the user's approval of an effect. Notes are never shared with another pot and are deleted with the pot. Pots read the user's approved USER entries but never write the user's memory
- `POST /api/images` (PNG, JPEG or WebP bytes, at most 1 MiB; returns `{ imageId }`) and `GET /api/images/:id` (the owner's picture, cached a year): pictures for avatars. A pot (`profile.avatarImage`), a group (`avatarImage`, set through `PATCH /api/threads/:id`) and the user (`avatarImage`) refer to one; replacing or removing it deletes the old picture
- `GET|PATCH /api/me` (`{ displayName, avatarColor, avatarImage?, revision }`, PATCH with `revision` and any of the three, `avatarImage: null` removes it): the user's own profile; pots call the user by `displayName`
- Threads also carry `unread` (messages after the user's read position), `lastMessage` (`authorKind`, `authorId?`, `authorName`, `body`, `createdAt`), `avatarImage` and `revision`; `POST /api/threads/:id/read` with `{ seq }` moves the read position, `PATCH /api/threads/:id` changes a group (`name`, `avatarColor`, `avatarImage`, `hostPotId`, `memberPotIds`, with `revision`), `DELETE /api/threads/:id` deletes a group
- A pot's money or token limit may each be `null` (off), never both; the API answers them as null. `GET /api/pots` and `GET /api/pots/:id` add `status` (`working`, `idle`, `unavailable`), `needsYou` and `budgetLeft` (`moneyMicros`, `tokens`, null when that limit is off). `pot.context` adds `budget` (units at or past 80 % of their limit); when a limit is used up, the pot's direct thread gets a system notice once per window
- `POST /api/pots/:id/retire/preview` with `{ mode: "archive" | "delete", targets?: [{ kind, ref, to: { kind: "pot", potId } | { kind: "user" } | { kind: "none" } }] }` (each held item's fit at its target, what stops, what is kept, and the pot's revision), `POST /api/pots/:id/retire` with the same and `revision`: archive or delete a pot. In order: hand over, drop what has no target (reminders are cancelled, works go to the user, groups lose their host), fail waiting wakes, then archive, or delete the pot and its session. A deleted pot's activity, messages and direct or DM threads keep its name (`authorName`) until the owner's activity retention
- `GET /api/usage?from&to[&tz]`: the owner's usage ledger by day, model, actor and purpose
- `GET /api/workspaces`
- `GET /api/sessions`. Sessions are created only by sending a first message (`/api/conversation-submissions/*`); the Gateway's own schedule and pot work sessions use the Node-only `POST /api/session-creations/internal`. A new session starts as `New session` (`nameSource: "auto"`), and the agent's generated title replaces it, reported as a `session_renamed` event.
- `PATCH /api/sessions/:id` takes any of `{ "name", "pinned", "settled" }`. A `name` renames the session and marks the name as user-chosen, so generated titles no longer replace it. `pinned` and `settled` are booleans that organize the sidebar (sessions report them as `pinnedAt` / `settledAt` timestamps, or `null`); only the gateway stores them, and they do not change the session's activity time.
- `GET /api/sessions/:id/snapshot`
- `POST /api/sessions/:id/commands`: every command needs the held control lease (`clientId`, `generation`) except a plain `stop`, which any of the owner's clients may send with its `clientId` alone
- `GET /api/sessions/:id/control`: the lease, with `holder: { name, kind: "device" | "browser", lastActionAt }` naming the client that holds it and when it last sent a command or an answer in this session (apps ask once before sending when it was within 30 seconds)
- `POST /api/sessions/:id/control/{acquire,heartbeat,release}`; acquire and heartbeat take an optional `clientName` (1 to 60 characters) that the Gateway keeps for a browser and never forwards to the node. Acquire and release publish a `control_changed` session event `{ clientId, holder }` (`null` when released), so every device knows at once who controls the session
- `GET /api/clients` (the account's clients that took control, most recent first: `{ clientId, name, kind, deviceId?, lastSeenAt }`, to name a `clientId` seen in events), `PUT /api/clients/:clientId` with `{ name }` (renames a browser), `GET|PATCH /api/device` with `{ name }` (a paired device reads or renames its own record, without a management grant; the record has `expiresAt`, the end of its maximum window, `idleExpiresAt`, when it ends without use, and `maxAgeMs`, the length of the maximum window; the token dies at the earlier end), `POST /api/device/rotate` (see [Token rotation](#token-rotation)). A paired device is named by its device record; a browser by the name it sent, else one read from its user agent ("Chrome on macOS")
- `POST /api/sessions/:id/interactions/:interactionId/answer` with `{ clientId, answer }`: any of the owner's clients may answer without control; the node keeps the first answer and a later one is refused as no longer answerable. Snapshots list pending questions and those that ended in the last 10 minutes with their `status` (`answered`, `cancelled`, `expired`, `stale`), `answeredBy` (a `clientId`, named by `GET /api/clients`) and `resolvedAt`; `interaction_answered` events carry the same
- `GET /api/sessions/:id/interactions/:interactionId`: one question's state for the background client, without a snapshot: `{ id, sessionName, state: "pending" | "answered" | "expired", epoch, question: { kind, title, message }, choices, expiresAt, controlHolder, answeredBy }`. A cancelled or stale question reads as `expired`. `choices` lists `{ id, label }` for a single choice with 1 to 3 options of at most 100 UTF-16 units each, else it is empty; `id` is the answer's `value`. `controlHolder` is the holder of the live lease (as in `GET …/control`) with the lease's `clientId` added, so a background client can tell its own lease from another device's; a lease whose client has no record is `{ clientId }` alone. It is `null` when no lease is live. `answeredBy` is `{ deviceName, at }` or `null`. The Gateway's own confirmations (schedule, calendar and memory proposals) are found only while they wait; once answered or expired they are `404` here
- `POST /api/sessions/:id/uploads` with raw bytes; PNG/JPEG/GIF/WebP are sniffed and sent to the model as images, anything else needs `?filename=` and is copied into the session's workspace (`.pirc/uploads/`) for the agent's file tools to read; stored on the session's node
- `GET /api/models` lists the gateway's models (identical for every session and node; an optional `sessionId` is only checked for access): `{ models, defaultModel }`. Each model carries `thinkingLevels`, the ordered levels it accepts from `minimal`, `low`, `medium`, `high`, `xhigh` and `max` (empty when `reasoning` is false; `xhigh` and `max` only when the model maps them). `defaultModel` is the configured `{ provider, id, thinking }`, or `null` when none is set.
- Model backends (single-user, global; responses are `Cache-Control: no-store` and never contain keys, tokens or file endpoints): `GET /api/providers`; `POST /api/providers` with `{id, api, baseUrl, apiKey?, models}`; `PUT|DELETE /api/providers/:id` (`apiKey` omitted keeps the saved key, `""` clears it; deleting `oauth:<provider>` logs out); `PUT /api/providers/default-model` with `{provider, id, thinking?}` or `null`; setup helpers `GET /api/providers/presets` (pi-ai catalog services and local servers; saving with `preset` keeps catalog request compatibility), `POST /api/providers/discover` (the endpoint's model list) and `POST /api/providers/test` (one tiny request) for an unsaved form, where an omitted `apiKey` reuses the edited web backend's `backendId` key
- Subscription login sessions: `POST /api/provider-auth/sessions` with `{providerId, policyConsent?}`; `GET|DELETE /api/provider-auth/sessions/:id`; `POST /api/provider-auth/sessions/:id/input` with `{promptId, value?}`. A session exposes the authorization link, pending prompts (`prompt`, `manual` callback URL), progress, status and expiry; it expires after 10 minutes
- `GET /api/schedules/:id/runs/:runId`: one run's state for the background client: `{ run: { id, scheduleId, title, state, dueAt, startedAt, finishedAt, sessionId, reason } }`, where `title` is the schedule's title. `reason` says why a missed, failed or skipped run did not finish (at most 300 characters); it is `null` for other runs, whose result stays in `GET /api/schedules/:id`
- Push notifications: `GET /api/push` (`{ publicKey, subscriptions }`), `POST /api/push/subscriptions` with `{ endpoint, keys: { p256dh, auth }, kind?, name? }` (a device token's subscription goes with its token), `DELETE /api/push/subscriptions` with `{ endpoint }` or `{ id }`, `POST /api/push/test`. See [Notification preferences](#notification-preferences)
- `PATCH /api/push/subscriptions/:id` with `{ revision, levels?, quietHours?, timeZone?, lockScreen?, digestAt? }`: change one target's preferences. The answer is `{ subscription }`, the target as `GET /api/push` lists it, with the new `revision`. A stale `revision` is `409 revision_mismatch` with the current target in `details.subscription`. Another user's or an unknown target is `404`; a bad value is `400`
- Pairing v2: `POST /api/pairing/requests`, `GET /api/pairing/approvals/:id`, `POST /api/pairing/approvals/:id/{approve,deny}`, `POST /api/pairing/requests/:id/claim` (see [Pairing v2](#pairing-v2))
- Paired devices (forward auth only; `Cache-Control: no-store`): `GET /api/devices` lists `{id, name, createdAt, lastUsedAt, expiresAt, idleExpiresAt}`. Here `expiresAt` is when the token dies if it is not used again (the earlier of the idle and the maximum window) and `idleExpiresAt` is the end of the idle window. Note that `GET /api/device` names the maximum window `expiresAt`; `POST /api/devices` with `{name}` returns `{device, token}`, the only time the token is shown; `DELETE /api/devices/:id` revokes it
- WebSocket `GET /api/events?sessionId=...&cursor=<epoch>:<sequence>`
- WebSocket `GET /api/hints?pots=1&threads=1&…` (any of `directory`, `memory`, `schedules`, `sessions`, `pots`, `threads`, `approvals`, `activity`, `budgetRequests`, `notifications`, `causalRoots`, at least one): the same change hints as `/api/events` without a session, as `{ "type": "<kind>_changed" }` frames. Nothing is replayed: a client reads its lists again after each (re)connect, and a client that falls behind is closed with 1013
- `GET /api/nodes` lists online nodes; `GET|POST /api/workspaces` lists workspaces or adds one on a node
- Side panel, read-only: `GET /api/sessions/:id/git/{status,diff,log}`, `GET /api/sessions/:id/git/commits/:sha`, `GET /api/sessions/:id/files[/content]?path=...` (confined to the workspace), `GET /api/sessions/:id/panel/state` (workspaceMemory, background tasks, teammates) and `GET /api/sessions/:id/panel/background/:taskId`. A `panel_changed` event tells clients which sections to refetch.
- Terminals (run on the session's node; the stream is relayed over the node link): `GET|POST /api/sessions/:id/terminals`, `POST /api/sessions/:id/terminals/:terminalId/close`, and WebSocket `GET /api/sessions/:id/terminals/:terminalId/stream`, which replays recent output on connect. Creating, closing, typing and resizing require a live control lease. Terminal creation rechecks it at spawn; queued input and resizes recheck the original controller, connection and terminal environment at each actual PTY operation, including after backpressure. A takeover or accepted environment fence refuses the remaining input; closing drops the writer queue. Already-delivered input cannot be recalled.

### Notification preferences

Each push target (a subscription) has its own settings. The Gateway applies them before it sends anything, so a muted category is never sent.

- `levels` maps each category to `immediate`, `digest` or `off`. The categories are `needs_you` (agent questions; missed, failed or waiting schedule runs; model approvals; budget requests; handovers), `done` (a completed schedule, a pot's reply, an observation notification), `progress` (a pot opening work) and `calendar` (calendar reminders). The defaults are immediate, digest, off and immediate.
- `quietHours` is `{ start, end }` in local `HH:MM`, or `null` (the default). It may cross midnight (`end` before `start`). During quiet hours `needs_you` is sent as a silent notification, `calendar` is sent at its own level, and `done` and `progress` items that would be sent at once are held.
- `timeZone` is an IANA name or a UTC offset. A new target starts in `PIRC_TIMEZONE`.
- `lockScreen` is `hidden`, `title` (the default) or `full`. The app uses it when it shows a notification.
- `digestAt` is the local time of the daily summary, `HH:MM` (default `18:00`).
- Each target also has a `revision` that every change raises.

Items at level `digest` are not pushed one by one. The Gateway sends one summary per target at its digest time and one when its quiet hours end, each only when items wait. The summary at the end of quiet hours lists the held items and the digest items, and nothing else. When the digest time falls inside quiet hours, the summary waits until they end. A change to `digestAt`, `quietHours` or `timeZone` counts summary moments from the change on; a change that ends quiet hours (removes them, or moves them off the current time) sends what they held at the next tick. A summary whose push fails keeps its items and is tried again at the next tick. The summary sender runs every minute and once at startup, so a Gateway that was offline sends a missed summary on its first tick. A summary push has `tag: "summary"` and `target: { activity: true, summary: { count, categories } }`; its body lists the items' titles. At most 100 items wait per target.

Every push payload is encrypted for its target and holds no secret. It has `{ title, body, tag, target, at }`, the `category` (except the test push), the target's `lockScreen` and `silent: true` during quiet hours. The app reads the state from the Gateway before it shows any answer.

- `title` and `body` are English. A push whose title is made from a name (a pot's, a schedule's, an event's) also carries `text: { key, args }`, so the Android app words it in its own language; the keys and their arguments are in `crates/pirc-gateway/src/push/text.rs`. Fixed English titles and bodies are matched as sent. A key or text the app does not know is shown as sent, and the web shows `title` and `body`.
- Question pushes (`kind: "interaction_created"`) add `interactionId`, `interactionEpoch`, `sessionName` (the session's name, so the phone words the title itself), `expiresAt` and, for a single choice with 1 to 3 options of at most 100 UTF-16 units each, `choices: [{ id, label }]`. Other questions send no choices. To fit in one Web Push record (under 3 KB), the Gateway omits the choices first, then shortens the body. If necessary it also omits the session name and `text`, and finally clears the body.
- `interaction_answered` pushes add `answeredBy: { deviceName, at }`, so other devices can say who answered. These updates follow the target's preferences too: they go only where the question went on its own (level `immediate`), silently during quiet hours, and never into a summary.
- A missed run opens `{ schedules: true, scheduleId, runId }`; the background client reads the run with `GET /api/schedules/:id/runs/:runId`.
- Pot pushes name their target: `{ approvalId }` (a model approval), `{ budgetRequestId }` (a budget request), `{ potId, threadId }` (a pot's reply, a handover or opened work) and `{ activityNotificationId }` (an observation notification). A pot's reply is not in the push.

Mutations that affect the agent require `{clientId,generation}` from a live control lease. Commands additionally require a client-generated `commandId`. Reusing the ID with the same canonical payload returns the known command; using it with a different payload returns `409`.

### Client version

Every request to `/api/*` except `/api/health` and `/api/capabilities` names the client and the API version it speaks: the header `X-Pirc-Client: <app>/<version>`, sent exactly once (for example `web/2`). WebSocket upgrades, which browsers cannot give custom headers, may instead pass `?client=<app>/<version>`. The Gateway serves exactly one version (`API_VERSION` in `crates/pirc-gateway/src/capabilities.rs`); anything else is answered `426 client_upgrade_required` before routing, with a message asking the person to update or reload. Clients learn what is enabled from `GET /api/capabilities`, never from a version string.

### Request shape

Every state-changing request (any method other than `GET`, `HEAD` and `OPTIONS`), from a browser identity or a device token alike, must have one of two shapes:

- the header `X-Pirc-Request: 1`, sent exactly once with exactly that value (empty bodies and raw uploads need this form), or
- a single `Content-Type` whose media type is `application/json` (parameters such as `charset` are allowed, the case does not matter) and a non-empty body that parses as JSON.

A request with neither is answered `415` with the code `request_shape_required` and nothing is done. A JSON declaration with an empty or invalid body is refused the same way; it is never treated as a raw body. The check runs in the authentication middleware after the identity checks and before routing, so every route, including ones added later, is covered. The message is for a person reading a client that predates the rule ("This version of the app or page is out of date. Reload the page or update the app."); clients match on the code. It adds to the proxy, Host, Origin, identity, device-scope, ownership and control-lease checks and replaces none of them. Clients should send the header on all writes and JSON where a body exists. Reads need neither.

Replies are `application/json`, `text/plain; charset=utf-8` (a relayed string) or `video/webm` (recordings); a reply declaring another type is replaced by an internal error, and every reply carries `X-Content-Type-Options: nosniff`.

### Streaming semantics

Session command payloads also accept `edit_message` with `{entryId, message}` and `switch_branch` with `{entryId}`. Both require the current control lease and an idle session. Editing creates a new user-message version, retaining image blocks, then regenerates the response; switching selects that user version's latest continuation without inference. Snapshot history includes stable `entryId` values and user-message `branches: [{entryId, text, selected}]`. Clients refresh the snapshot after a branch command or completed turn to obtain persisted entry identities. The node stops the idle runner before selecting the durable branch and initializes a fresh runner so cached feature state cannot leak from the previous conversation. Tool side effects are not rolled back.

Gateway cursors are `<runnerEpoch>:<sequence>`. A cursor outside the bounded in-memory buffer or from another epoch yields `reset`; clients then fetch a snapshot. `message_update` deltas are assembled for the live partial message, while `message_end.message` replaces the partial as authoritative history. A run finishes only on `agent_settled`, not `agent_end`.

### Crash semantics

At startup (of the gateway or a node) unfinished runs become `interrupted`, pending interactions become `stale`, leases are deleted, and commands left `dispatched` become `outcome_unknown`. Such a command is never retried automatically. A runner crash applies the same uncertainty rule to outstanding dispatched commands.

### Queue semantics

`steer` joins the running run once the current assistant message's whole tool batch has finished, before the next model call; no tool call is skipped. `follow_up` waits until the run would otherwise stop. `send_now` (`{queue: 'steering'|'followUp', index, message}`, `index` counting only the queue's user messages, `message` required to match) moves a queued message to the front and interrupts only the current turn: a streaming reply is aborted (the model is told it was interrupted, with its partial text), a running tool is aborted, and the batch's remaining calls are skipped. The run itself continues, so goals, team waits and background notices are unaffected. A message that is no longer queued is rejected.

### Stop semantics

`stop` sends `clear_queue` before `abort`; cleared steering/follow-up text is returned in the command result. This does not guarantee termination of arbitrary extension background jobs or team children.

Runner teardown is separate from conversational `stop`. The native Linux backend
observes bubblewrap's namespace init over a private status pipe and pins it with a
pidfd. Teardown requests termination of that captured namespace and waits briefly
for its handle to report exit, including descendants that changed process groups.
Missing or late identity remains unconfirmed. A durable launch journal now survives
Node restart. Inside an accepted transition fence, a drain can revalidate saved
Linux identities with fresh kernel handles in bounded batches; unknown launches
and historical epochs remain explicit unresolved evidence. This now prevents new native Linux Agent work before process identity and launch
permission commit. Unknown trusted-wrapper exit is still unknown, and it does not
cover macOS, approved host commands, panel terminals or every admitted effect. The transition receipt exposes
`sandboxProcesses` counts but still never claims `revocationConfirmed`. See the
[current U4 evidence and remaining gates](historical-records.md#retired-plans-2026-11-24).

## Data

Each process keeps its own SQLite below its `PIRC_STATE_DIR`. The gateway's holds the session index, leases, and command outcomes; a node's also holds runs, interactions, and uploads, and its state directory contains the agent session JSONL files (the conversation source of truth) and uploaded files. Non-image uploads are also copied into the workspace at `.pirc/uploads/` so the agent's read/bash tools can reach them (that directory is writable by the uploader but protected from the agent's own writes).

Same-account gateways and nodes register private directories automatically; see [same-account isolation and its startup snapshot limit](../deploy/sandbox-and-browser.md#same-account-nodes-and-gateway). Restart existing agent sessions after all daemons are upgraded.
