# Chat and coding node configuration

`pirc-node` and `pirc-node chat` read their configuration from environment variables (`crates/pirc-config/src/`, `loadNodeConfig`) plus a per-node agent config directory. Run one node per machine that has workspaces, as an unprivileged account that owns exactly the repositories, credentials and tools the agents should reach. Never run a node as root.

Sandbox and browser settings have their own page: [Sandbox and browser](sandbox-and-browser.md).

## Experimental checkpoint capture

`PIRC_CHECKPOINT_WORKSPACES` is an optional JSON array of **local workspace ids**
(for example `["pirc"]`, without the node prefix). It is absent/off by default;
`[]` also disables it. Restart the node to change the selection. Only Work
directories using the built-in agent's file tools are covered. Enabled directory
workspaces expose experimental user recovery actions in the Web/native Android
Git/changes panel, including non-Git workspaces. Agents cannot confirm recovery.
Recovered workspaces inherit capture opt-in. Removing the selection stops new
capture; existing journals remain available for adopted workspace execution.

The node keeps a separate SQLite operation journal and SHA-256 content objects
in `$PIRC_STATE_DIR/checkpoints/`. The node's registered private state protects
this directory from sandboxed agents; keep state outside the workspace and
include checkpoint objects in private-data backup/access policy. Files and
state are never reset, restored or committed by capture. Raw object bytes are
not sent to the agent. Authorized user file previews are relayed through Gateway;
only bounded text is returned, with binary/excluded/truncated flags.

Direct `write`/`edit` observations include the actual dirty preimage and bounded
postimage, file absence and executable bit. The node binds owner, workspace,
session, epoch and run, and creates the group/operation ids. An edit with a stale
eligible preimage is refused before that file-tool write. This is still an
**observational** journal: an editor or another process can write between the
observation and the tool's mutation. It does not prove exclusive ownership or
authorize automatic undo. Shell/PTC/team/custom-tool starts record explicit
coverage gaps; child effects, hooks, panel terminals and external writers do
not acquire individual attribution. Missing coverage never means no changes.
An explicitly allowed file outside the selected workspace retains its existing
write permissions but is reported as uncovered; capture does not read that path.

Ignored untracked files are excluded using Git in the existing read-only
sandbox; tracked files remain eligible even when their names match ignore rules.
The rules are those of the repository the workspace folder belongs to, also one
above it, unless that repository ignores the folder as a whole. Sandbox failure
does not fall back to host Git or imply eligibility: a file Git cannot answer
for, such as one in a submodule, is written and not recorded. Effective
deny-read paths, `.git`, `.pirc`, common build/dependency directories, nested
repositories, symlinks, hard links, special files and mount crossings are
excluded. File contents are limited to 10 MiB each. A truncated or changed read
does not become a valid version.

Initial logical storage limits are 960 MiB of unique content plus a 64 MiB
SQLite metadata ceiling, with metadata admission headroom reserved for closing
and recovery. There are at most 100 captures per workspace and 1,000 operation
records per capture. Closed unpinned captures expire after seven days; sweeps
run on startup, capture activity and hourly while the node is running. Active
and pinned evidence is retained. Transient SQLite journals, temporary object
files and filesystem overhead need additional disk space; these limits are
not a filesystem space reservation. A full store or a file which cannot be read
does not stop a write: the entry says that it cannot be undone, or, with no room
for an entry, the agent's notification does. A failed postimage produces an
incomplete-checkpoint notification without retrying the completed write.

Restart marks unfinished observations as interrupted/incomplete. Missing or
corrupt objects fail manifest readback. Session deletion removes its unpinned
references, its prepared copies and only unreferenced objects; a copy which was
continued in stays as its own conversation, and pinned evidence blocks deletion
until reviewed. A recovery job also retains its source capture and current/candidate
objects, independently of explicit pins. No workspace path is passed to blob
cleanup.

The trusted-node recovery factory prepares independent copies under
`$PIRC_STATE_DIR/checkpoints/workspaces/<job-id>/root`. Original workspaces and
Git metadata remain untouched. In the Checkpoints panel, review the observed
operation and preview, prepare the copy, explicitly keep unresolved current
content, then continue into a new blank conversation. A prepared copy stays
listed until it is released. Access control lists and other extended file
attributes are not copied. This does not copy old
conversation context, replay tools or transfer memory. Before adoption, a change
of a file the copy holds invalidates it (ignored files, the repository's own
files and excluded folders do not); after adoption it is an independent user workspace
and later edits are never overwritten by retries. The origin link returns to
the source conversation. Repeated confirmation opens the same new conversation.

Gateway and Node must use the same Node protocol
([`NODE_PROTOCOL_VERSION`](../../crates/pirc-protocol/src/lib.rs)) for private recovery workspace
registration. The Node's main database ([`SCHEMA_VERSION`](../../crates/pirc-node/src/store/mod.rs))
and the Gateway's ([`SCHEMA_VERSION`](../../crates/pirc-gateway/src/db.rs)) migrate when they
start. Older peers fail version checks, and older nodes refuse the checkpoint journal.
Retain a private backup before a deliberate downgrade. Recovery workspaces are
owner-private, including after reconnect. The new memory pipeline is integrated:
recovery conversations can use their own history/handoffs, while repository
memory remains disabled for recovery workspaces to protect the original ledger.
Upgrades keep the memory, calendar and checkpoint data that earlier schemas
wrote.

Copy limits default to 256 MiB and 20,000 entries (ignored files do not count),
with a separate 1 GiB logical reservation ceiling for copies no conversation is
in and 64 MiB free-space headroom. A folder or file which cannot be read is
listed and left out. Retained current/candidate
blobs also count against the existing content-object ceiling. Quota or IO errors
fail the job; these logical reservations do not guarantee physical free space.
Prepared copies, failed and interrupted ones included, are **not** automatically
deleted: the panel's Release removes one, as does deleting its conversation.
Opened recovery workspaces are never removed this way. Do not manually remove
referenced objects or run recursive cleanup against user recovery workspaces.

Only a fresh, version-checked in-process continuation ticket can open an
isolated native sandbox at a recovery root. Its file lock remains held through
sandbox cleanup, source writes are denied, and source path restrictions carry
over. Global extra write paths and shared `/tmp` grants are removed; only the
session's private temporary directory stays writable. Custom srt wrappers cannot
use this isolation mode. Legacy shared directories remain observational, and
Local macOS real-process continuation, multi-client HTTP/WebSocket, restart and
SIGKILL acceptance pass; all checkpoint API replies explicitly disable caching.
Linux runtime/full-disk and real-device continuation acceptance is still pending.
See [Checkpoints](../development/historical-records.md#retired-plans-2026-11-24).

## Identity and link

Nodes do not pair the way phones do. To add a node (the chat node too), add an entry `"<nodeId>": "<secret>"` to the gateway's `PIRC_NODE_TOKENS`, restart the gateway, and start the node with the same `PIRC_NODE_ID` and `PIRC_NODE_TOKEN`. See [Gateway](gateway.md) for `PIRC_NODE_TOKENS` and [Secrets](secrets.md#generating) for generating the token. Phones pair with device tokens instead ([Device tokens](../development/gateway-and-node.md#device-tokens)).

| Variable                             | Required | Default | Meaning                                                                                                                                               |
| ------------------------------------ | -------- | ------- | ----------------------------------------------------------------------------------------------------------------------------------------------------- |
| `PIRC_NODE_ID`                       | yes      | —       | `[a-zA-Z0-9_-]{1,100}`; must be a key of the gateway's `PIRC_NODE_TOKENS`. Workspaces show as `<nodeId>:<workspaceId>`.                               |
| `PIRC_NODE_TOKEN`                    | yes      | —       | The matching secret (≥ 32 characters).                                                                                                                |
| `PIRC_DAEMON_URL`                    | yes      | —       | The gateway's origin, e.g. `wss://pirc.example.ts.net`; the node appends `/node/connect`. Plain `ws://` only for `127.0.0.1`, `[::1]` or `localhost`. |
| `PIRC_ALLOW_INSECURE_NODE_TRANSPORT` | no       | `false` | Development only: allow `ws://` off loopback.                                                                                                         |
| `PIRC_ALLOWED_USERS`                 | yes      | —       | Users this node acts for; normally the gateway's list. The node re-checks every relayed request against it.                                           |

## State

| Variable                    | Default                   | Meaning                                                                                                                                                         |
| --------------------------- | ------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `PIRC_STATE_DIR`            | `./.state`                | Sessions, uploads, SQLite, browser profiles, workspace memory, chat directories. Set it explicitly.                                                             |
| `PIRC_DATABASE_PATH`        | `$STATE/gateway.sqlite`   | The node's own SQLite (sessions, runs, interactions, uploads, workspaces).                                                                                      |
| `PIRC_SESSIONS_DIR`         | `$STATE/sessions`         | One directory per session holding `session.jsonl` (the conversation source of truth).                                                                           |
| `PIRC_PARTICIPANT_SOCKET`   | `$STATE/participant.sock` | The owner-only socket (mode 0600) for the updater on this host, an update participant (P69). An absolute path, or `off`.                                        |
| `PIRC_UPLOADS_DIR`          | `$STATE/uploads`          | Uploaded files.                                                                                                                                                 |
| `PIRC_LOG_DIR`              | unset                     | Also write the log to `node.jsonl` here, rotated ([Logs](../development/gateway-and-node.md#logs)). An absolute path; the log directory is private to the node. |
| `PIRC_WORKSPACE_MEMORY_DIR` | `$STATE/workspace-memory` | Per-repository memory ledgers appended by the node on behalf of builtin agents; mirrored to the gateway (without paths) for the assistant.                      |
| `PIRC_MEMORY_MIRROR_MS`     | `30000`                   | How often new workspace memory is mirrored.                                                                                                                     |

The state directory is also the natural `HOME` of the node account (build caches land there). Under the sandbox, agents cannot read it except their own session directory and their workspace's memory ledger.

Keep `PIRC_STATE_DIR` outside built-in credential paths such as `~/.local/pirc-node` (`SENSITIVE_HOME_PATHS` in `crates/pirc-policy/src/lib.rs`). The builtin agent now delegates persistent writes to the node, but custom runtimes relying on direct writes still fail with read-only filesystem errors there. Use a dedicated directory such as `~/.local/state/pirc-node` or `/var/lib/pirc-node`.

On Linux, also keep the `pirc-node` executable out of any directory hidden from agents (`denyRead`, `~/.local/pirc-node`): the sandbox bridge runs that same executable inside the sandbox.

## Workspaces

| Variable          | Default | Meaning                                                                                                                                                                                                 |
| ----------------- | ------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `PIRC_WORKSPACES` | `[]`    | JSON array of `{ "id"?, "mode"?, "path", "displayName"?, "defaults"? }`; `mode` defaults to `directory`. `path` may start with `~/`. IDs default to `workspace-<n>`, names to the directory's basename. |

An empty list is fine: the web's **Add workspace** (`POST /api/workspaces` with `{ nodeId, path, displayName }`) adds one to an online node. The app lets you browse the folders in the node account's home, except those with credentials or the node's own state, or has the node create `~/pirc/projects/<name>` (P90). The node persists it in its database and advertises it again after every reconnect. Web-added paths must already exist and resolve (symlinks followed) **inside the node account's home**; `PIRC_WORKSPACES` has no such restriction, so use it for `/srv`-style paths.

An entry without `id` is matched to its workspace by canonical path, so reordering, removing or inserting entries keeps each previously registered workspace's ID, including a web-added one, and its sessions stay in that directory; removing an entry leaves its stored workspace and sessions in place. A new path gets an unused `workspace-<n>` ID (a fresh install keeps `workspace-1`, `workspace-2`, ... in list order), never reusing another workspace's or a deleted workspace's ID. An explicit `id` must match the path already registered for it: if it belongs to another stored path, or the path is registered under a different ID, the node refuses to start and names the `PIRC_WORKSPACES` item. Duplicate paths and duplicate explicit IDs are refused.

A conversation can be given more folders, each with `read` or `write` access (`/api/sessions/:id/grants`; **Add a folder** in the app, or the agent asks and you agree). Without `PIRC_GRANT_ROOTS` they come from the home folder of the node's account: not the home folder itself, and no folder that is, holds or lies in a credential store or the node's own state. `PIRC_GRANT_ROOTS`, a JSON array of absolute folders, replaces that: then folders come only from below the ones it names, for example on another disk. A `deny` may also target a folder inside the workspace; it overrides grants and the workspace, and refuses host commands and host terminals for that conversation while active. Reads outside the Node's private state are not restricted by the sandbox, so a `read` grant widens nothing; deny is what restricts reads. A folder that is added or removed counts from the next message: what is running, also in the background, and open terminals keep the access they had. A `deny` and its removal stop the conversation's runner and isolated terminals at once. While an environment switch is pending, only a deny or a revoke is accepted, and it makes the switch need a new review. The Gateway relays these routes unchanged.

Workspaces are an execution allowlist: sessions only ever run in a listed directory. Several sessions may share a workspace; concurrent writes are serialized by the node's write broker (a second session gets `workspace_busy` until the first run ends).

### Work without a project

A node that takes projects also has one workspace for **Standalone** Work, with the ID `standalone-work` (an entry of `PIRC_WORKSPACES` cannot use that ID). Each conversation in it has a folder of its own, `~/pirc/work/<date>-<short id>`, which the node makes when the first message arrives; opening the page makes nothing. **Settings → General** in the app sets another place for each host. That is for new ones: folders that exist stay where they are. When the place is on a disk that is not there, no standalone Work starts, and nothing is made in its stead.

- The folder is private to the node's account (0700). It is an ordinary folder and stays when the conversation is deleted. An empty, write-protected `.pirc` folder can remain in it from the sandbox.
- What an agent can open there is narrower than in a project: see [Standalone Work sees only its folder](sandbox-and-browser.md#standalone-work-sees-only-its-folder).
- There is no project config, no memory of the project, no recap and no checkpoint for it, and it cannot be moved to another workspace or host.
- A folder that was removed by hand is not made again by itself. The conversation says so and offers an empty one.
- It does not count toward the limit below. A node that already has 200 projects offers standalone Work once one of them is archived.

A node accepts at most 200 workspaces and a workspace at most 100 roles.
Conversations do not count: any number of them share a workspace's one place.
Removing a workspace in the app frees its place at once (see
[Session UI](../guides/session-ui.md)): the running node archives it, by the rules of the
command below and in the same list. Never delete rows or files from the node state for
this.

- Its folder, conversations and settings stay. Adding the same folder in the app brings the
  same workspace back with its ID; a full node refuses that and changes nothing.
- While something runs in it, the app says what: a conversation, a terminal or a command, or
  that a conversation is being created, moved or deleted. An agent that only waits for a
  message is ended.
- A node that is away archives it when it is back. Until then the app hides the workspace and
  shows under **Hosts** that it waits.
- A workspace named in `PIRC_WORKSPACES` is removed there first: take its entry out and
  restart the node, then remove it in the app.
- Recovery and managed workspaces are only hidden, and go on counting. So does every
  workspace of a node before this version until the node is updated.
- A node that had no place for standalone Work offers it at its next connection.

The command does the same without the app, for a node that is stopped.

### Archiving a workspace

Stop the node before running `pirc-node archive`. Use the same environment as the
node (in particular `PIRC_STATE_DIR`, `PIRC_DATABASE_PATH`, `PIRC_CONFIG_DIR`,
`PIRC_SESSIONS_DIR`, `PIRC_UPLOADS_DIR`, `PIRC_WORKSPACE_MEMORY_DIR` and
`PIRC_BROWSER_PROFILES_DIR`), for example by loading its environment file in the
service account's shell. The tool holds an exclusive lock in
`$PIRC_STATE_DIR/node.lock` that a running node also holds, so it refuses to run
while the node is up.

Back up the node's full state first while it is stopped: the database
(`PIRC_DATABASE_PATH`), the state directory (including sessions, uploads,
workspace memory, browser profiles and the archive list) and the agent config
directory. Keep the backup private; it contains session history and credentials.

List archived and active workspaces, with each active one's mode and whether it
can be archived and why not:

```sh
pirc-node archive
pirc-node archive list
```

Preview and then apply archiving by workspace ID (repeat `--archive`, or put
several IDs after one `--archive`; the `nodeId:workspaceId` form shown in the app
is accepted too). Without `--apply` the command only validates and previews; it
changes nothing:

```sh
pirc-node archive --archive workspace_abc --archive workspace_def
pirc-node archive --archive workspace_abc workspace_def --apply
```

`--apply` writes `$PIRC_STATE_DIR/archived-workspaces.json` atomically as a
private file (mode `0600`) and first saves the previous version at
`$PIRC_STATE_DIR/archived-workspaces.previous.json`. No database row, session
transcript, upload or workspace file is deleted, and the database schema does
not change.

Only normal `directory` workspaces can be archived. The tool refuses workspaces
that use another mode (such as `pot`), the node's own or managed paths, checkpoint
recovery workspaces, and workspaces with work in progress (open runs; a runner
still starting; commands received or dispatched; pending interactions; reserved
session creations or incomplete cancellations; pending environment transitions;
approved host commands, side-panel terminals or sandboxed processes still
launching or running; sessions being deleted; or a workspace deletion fence).

After an archive, start the node again. Archived workspaces are not registered
with the gateway, do not count toward the 200-workspace limit, and direct node
requests naming their workspace or session IDs are refused with
`409 workspace_archived`. Existing sessions and history stay in place. If
`PIRC_WORKSPACES` still lists an archived workspace's canonical path or its
explicit `id`, the node fails startup and names the conflict; restore the
workspace or remove that entry from `PIRC_WORKSPACES`.

Restore archived workspaces by ID, preview first:

```sh
pirc-node archive --restore workspace_abc
pirc-node archive --restore workspace_abc --apply
```

Restoring is all-or-nothing across the workspaces named in one command. It is
refused if the node would exceed 200 active workspaces or if any restored
workspace has more than 100 roles (node-wide and workspace roles together,
including the built-in `general` role); the error says how many workspaces must
be archived first or which role files to remove. Restored workspaces keep their
exact workspace IDs, sessions, files and history.

To roll back an archive change, stop the node, then either restore the archived
workspaces with `--restore ... --apply` or copy the saved previous list over the
current one while keeping it private (`cp` then `chmod 600`, or run the restore
command). To roll back everything, restore the full state backup into an empty
state location with the node stopped. Never edit the database directly.

The archive list has no protocol or schema change and stays under the state
directory, so upgrades keep it; include `archived-workspaces.json` and
`archived-workspaces.previous.json` in state backups. A `pirc-node` version that
predates the archive tool does not read the list and re-registers archived
workspaces, so restore them (or upgrade again) before running an older binary
against this state. Malformed, unsupported-version or database-mismatched
archive lists fail startup closed; repair the file or restore the saved previous
list while the node is stopped.

## The chat node

Run `pirc-node chat` to host pots, or `pirc-node` for coding workspaces. Both use the same executable; the explicit `chat` subcommand selects the role, not an environment switch. `pirc-node chat` requires an empty `PIRC_WORKSPACES`. By default it accepts only the `pot` mode; coding nodes accept only `directory`. Set comma-separated `PIRC_MODES` to accept additional gateway-defined ids, for example `directory,review` or `pot,research`. Workspace creation follows the mode's workdir capability, not the node role. An explicitly empty list accepts no modes. Run at most one chat node, on an always-on host. On NixOS, `services.pirc.chat = true` selects `pirc-node chat` for the local runner.

The chat node keeps the `pots` workspace under `$STATE/chat/pots/`, with each pot session in its own private directory. See [Pots](../guides/pots.md).

## Agent process

The node executable supports the internal `agent` and `ptc-guest` commands and re-executes itself for those workers (`ptc-guest` runs one `ptc` script in the native QuickJS interpreter, with an empty environment, inside the agent's sandbox). These are not separately deployed executables. Keep the gateway and both node roles on the same release/protocol version ([Upgrades](upgrades.md#upgrade-order-and-the-node-protocol)).

| Variable                  | Default           | Meaning                                                                                                                                                                                             |
| ------------------------- | ----------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `PIRC_AGENT_COMMAND`      | this binary       | Executable started per session. Only set it to run a different build of the agent.                                                                                                                  |
| `PIRC_AGENT_ARGS`         | `["agent"]`       | JSON array placed before the agent flags.                                                                                                                                                           |
| `PIRC_CLAUDE_CODE_PATH`   | `claude` on PATH  | Absolute path of the installed Claude Code, for [Claude Code conversations](../guides/claude-code.md).                                                                                              |
| `PIRC_ANTIGRAVITY_PATH`   | `agy` on PATH     | Absolute path of the installed Antigravity CLI, for [Antigravity conversations](../guides/antigravity.md).                                                                                          |
| `PIRC_CONFIG_DIR`         | `~/.config/.pirc` | The agent config directory (below).                                                                                                                                                                 |
| `PIRC_TERMINALS`          | `true`            | Side-panel shells: isolated-work terminals in the sandbox, reviewed host-management terminals as the node account outside it ([Side-panel terminals](sandbox-and-browser.md#side-panel-terminals)). |
| `PIRC_TERMINAL_SHELL`     | `$SHELL`          | Shell for those terminals. Set it under systemd: `$SHELL` is then the account's shell, `/usr/sbin/nologin` for a system account.                                                                    |
| `PIRC_AGENT_ENV_ALLOW`    | —                 | Comma-separated variables of the node's environment passed on to agents anyway (e.g. `GITHUB_TOKEN`).                                                                                               |
| `PIRC_LEASE_TTL_MS`       | `30000`           | Control-lease heartbeat timeout.                                                                                                                                                                    |
| `PIRC_INTERACTION_TTL_MS` | `3600000`         | How long a question waits; then the run goes on unanswered. Unset, a pot's question waits `86400000`.                                                                                               |
| `PIRC_RPC_MAX_LINE_BYTES` | `8388608`         | Node ↔ agent JSONL line limit (8 MiB). Image inputs and `read` results over it are refused with an error instead of stopping the agent.                                                            |
| `PIRC_SHUTDOWN_GRACE_MS`  | `5000`            | Time agents get to exit on `SIGTERM` before being killed.                                                                                                                                           |
| `PIRC_UPLOAD_MAX_BYTES`   | as gateway        | Keep it equal to the gateway's.                                                                                                                                                                     |
| `PIRC_FILE_MAX_BYTES`     | as gateway        | Largest file of a conversation (100 MiB, also the maximum). A file needs about twice its size on the disk: the node keeps it, and gives the project a copy.                                         |

Everything the node starts (agents and their tools, approved host commands, side-panel terminals and git, Chromium, ffmpeg) gets an **allowlisted** environment (`crates/pirc-config/src/env_allowlist.rs`): `PATH`, `HOME`, `USER`, `LOGNAME`, `SHELL`, `LANG`/`LC_*`, `TERM`/`COLORTERM`/`TERM_PROGRAM*`, `TZ`, `TMPDIR`, `PWD`, `EDITOR`/`VISUAL`/`PAGER`, `XDG_*`, Nix and CA-certificate variables, `LOCALE_ARCHIVE`, display variables, a few toolchain directories (`CARGO_HOME`, `GOPATH`, `JAVA_HOME`, …) and non-secret `PIRC_*`. Everything else is dropped, including `PIRC_NODE_TOKEN` and every `PIRC_*TOKEN*`/`*SECRET*`/`*KEY*`/`*PASSWORD*`, `EXA_API_KEY`, provider keys (`ANTHROPIC_API_KEY`, …), `AWS_*`, `GH_TOKEN`/`GITHUB_TOKEN`, `SSH_AUTH_SOCK`, `GIT_*` and `*_PROXY` (the native sandbox sets its own proxy). Host-management terminals additionally keep `SSH_AUTH_SOCK`, since only the human types there; their login shell re-reads the user's profile. Isolated-work terminals get the sandbox's environment, without `SSH_AUTH_SOCK`.

[Claude Code conversations](../guides/claude-code.md) are the one exception: the node's `ANTHROPIC_*`, `CLAUDE_CODE_OAUTH_TOKEN`, `CLAUDE_CODE_USE_*` and `CLAUDE_CONFIG_DIR` are passed to them, and to no agent, because they choose the account and provider the installed program uses.

To give agents a credential on purpose (a `GITHUB_TOKEN` for the agent's own `gh`), either put it in the agent config's `env`, or keep it in the node's environment and name it in `PIRC_AGENT_ENV_ALLOW=GITHUB_TOKEN`. pirc's own secrets cannot be passed this way. `gh` and git need a few more settings to work inside the sandbox: see [Git and the GitHub CLI](sandbox-and-browser.md#git-and-the-github-cli).

## The agent config directory

`$PIRC_CONFIG_DIR` holds node-wide agent settings; copy those settings to each node.
Mode definitions are the exception: they belong only to the gateway and are
distributed over the node link, never loaded from node-local mode files. Agents
receive validated `PIRC_MODE` JSON; `PIRC_WORKSPACE_KIND` is retired. See
[workspace modes](../guides/modes.md).

```
~/.config/.pirc/
├── config.json     limits, features, hooks, env, allowedPaths, sandbox
├── AGENTS.md       global rules (optional; read when a mode selects agents:global)
├── roles/          roles: <name>.md, front matter + instructions (optional)
└── skills/         Agent Skills: <name>/SKILL.md (optional)
```

A role (`roles/<name>.md`) is what subagents, teammates and pot work sessions start in; agents pick a role, never a model. Built-in `general` is followed by node-wide `$PIRC_CONFIG_DIR/roles/`, then workspace `.pirc/roles/`; a later file replaces the entire earlier role with the same filename. Every front matter key is optional:

```markdown
---
description: Read-only code investigation
model: [anthropic/claude-haiku-*, '*/gpt-6-luna']
thinking: low
tools: [read, ls, find, grep]
---

Do not edit files. Cite file:line evidence and mark anything unverified.
```

`model` takes one `provider/model-id` or a list of up to 20 patterns, in order of preference; `*` matches within a provider or model id (`*/gpt-5`, `openai/*`). Each pattern expands in gateway catalog order, with duplicates removed. The agent starts on the first match. On a retryable failure before any text is emitted (for example a rate limit, overload, HTTP 408/409/5xx, timeout or dropped connection), it retries the current model through the normal delays (2 s, 5 s, 15 s), then moves to the next match for the rest of that run; each candidate uses the same in-place retries. The fallback is temporary: the next run starts on the session's selected model again, and the switch is not recorded as a model change. If you choose a model outside the role's expanded list, role fallback is disabled. A role with no matching models cannot be started.

`config.json` (every key optional):

```json
{
  "limits": {
    "bashTimeoutMs": 120000,
    "ptcTimeoutMs": 120000,
    "toolOutputBytes": 51200,
    "maxTurns": 200,
    "completionWaitMs": 60000
  },
  "features": {
    "workspaceMemory": { "model": { "provider": "openai", "id": "gpt-6-luna" } },
    "sessionTitle": { "model": { "provider": "openai", "id": "gpt-6-luna" } },
    "autoMode": {
      "mode": "auto",
      "useModel": true,
      "deny": ["^just switch\\b", "/nixos-rebuild/i"]
    },
    "agentTeam": { "limit": 4, "subagentLimit": 4 },
    "browser": { "enabled": true },
    "webSearch": { "enabled": true },
    "schedules": { "enabled": true },
    "skills": { "enabled": true },
    "goal": { "enabled": true, "minBlockedRounds": 3 }
  },
  "hooks": {
    "beforeTool": [
      { "command": "/usr/local/bin/pirc-guard", "matcher": "bash", "timeoutMs": 10000 }
    ]
  },
  "env": { "GIT_AUTHOR_NAME": "pirc agent" },
  "allowedPaths": ["~/shared-notes"],
  "sandbox": { "network": { "allowedDomains": ["api.example.com"] } }
}
```

- `providers` and `defaultModel` do **not** belong here any more; they are ignored with a warning (models live on the [gateway](gateway.md#model-backends)). Legacy `roles` and `features.agentTeam.kinds` JSON settings are also ignored with a startup warning; move them to `$PIRC_CONFIG_DIR/roles/<name>.md`.
- `features.*` is documented in the [tools and workflows guide](../guides/tools.md); repository memory settings are in [`docs/architecture/observational-memory.md`](../architecture/observational-memory.md). Each setting is checked on its own. A feature may be given as plain `true` or `false`; one whose switch cannot be read is off, and an unknown name is ignored. In `features.autoMode`, a `mode` that cannot be read is `read-only`, a flag that cannot be read is off, and the other settings stay as written. Every one of these is said in a warning at the start of a conversation. A `config.json` that is there but cannot be read (a link to nothing, for example) stops the agent from starting.
- Hooks (`sessionStart`, `beforePrompt`, `beforeTool`, `afterTool`, `agentSettled`) receive JSON on stdin; a `beforeTool` hook exits `2` to block a call. One that prints a JSON object to change the arguments has to print it whole and valid (at most 16 MiB), or the call is blocked. A `matcher` that is not a valid pattern holds for every tool, with a warning. `timeoutMs` (default `10000`) covers the whole hook: one that has exited while a process it started still holds its output has not ended. At the limit its process group is killed and it counts as failed, which in `beforeTool` blocks the call. Stop ends a running `beforeTool` or `afterTool` hook at once. They run inside the sandbox.
- `features.autoMode.deny`: regular expressions (or `/re/flags`) for commands you never want run without asking. A match makes the action dangerous: the agent must ask you, and teammates and subagents are refused. It is checked before anything else, in every approval mode (full access included), against the raw command, each unquoted command, the package.json scripts, Makefile/justfile recipes and shell scripts a command runs, tty input to background tasks and `ptc` scripts (an operation inside a script is checked like the same direct call). An invalid pattern is matched as literal text and the session shows a warning.
- `features.autoMode.mode`: the approval mode new sessions start in, `"auto"` (default), `"read-only"` or `"full-access"` (see the [tools guide](../guides/tools.md)); each session can switch its own in the web composer. The retired `enabled` still works with a warning: `false` means `full-access`, `true` means `auto`; `mode` wins when both are set.
- `allowedPaths` widens the file tools' write roots and the sandbox's writable paths (node config only; a project's `allowedPaths` never widens the sandbox).
- Skills: `$PIRC_CONFIG_DIR/skills/<name>/SKILL.md` reaches every session on the node; `~/.agents/skills/` of the node account is read too (lowest precedence); `<workspace>/.pirc/skills/` is per project. Programs a skill runs must be on the node's `PATH`.

Workspaces may add `<workspace>/.pirc/config.json` with only `allowedPaths`, `env`, `hooks` and `defaultModel`, plus `<workspace>/.pirc/AGENTS.md` and role files in `<workspace>/.pirc/roles/` (a workspace role may replace a node role of the same name; role lists say so). A repository's `hooks`, `env`, `allowedPaths` and `defaultModel` are **ignored until you trust them** in the workspace's Settings page, which shows exactly what they contain; trust is tied to their content, so any later change to them is ignored again until you trust it anew, and sessions say when they were ignored (naming the model a `defaultModel` would have chosen). Teammates and subagents read the project config from the workspace root only, and their working directory must stay inside the workspace or its allowed paths. Agents cannot write any `.pirc/` directory in the workspace.

## Signals and lifecycle

- `SIGTERM`: gives agents `PIRC_SHUTDOWN_GRACE_MS` to abort and exit, closes the link, then exits. Runs in progress are recorded `interrupted`, with what they had produced.
- An agent ends by itself when its node is gone. A starting node also ends agent processes of its own that are still running, which it knows by PID and start time.
- On reconnect after a gateway restart, the node re-registers its workspaces, and the gateway bumps the event epoch so clients refetch snapshots.
- A node whose network dies silently (a cable pulled, a Wi-Fi change, a NAT that dropped the connection) notices within about 45 seconds: it sends a WebSocket ping with every 15-second heartbeat, and a link that has heard nothing from the gateway for 45 seconds (no message, ping or pong) is closed with the log line `the gateway link was silent for N s`, after which the node reconnects as usual. A gateway of any earlier version answers the pings, so no upgrade is needed; a reverse proxy must pass WebSocket ping and pong frames through, as common proxies do.
- A node whose protocol version differs from the gateway's is closed with code `4426` and logs `daemon rejected this node protocol version`; see [Upgrades](upgrades.md#upgrade-order-and-the-node-protocol).

## Minimal environment file

```sh
PIRC_NODE_ID=workstation
# At least 32 random characters, matching the gateway's PIRC_NODE_TOKENS. Comments go on
# their own line: systemd reads a trailing comment as part of the value.
PIRC_NODE_TOKEN=…
PIRC_DAEMON_URL=wss://pirc.example.ts.net
PIRC_ALLOWED_USERS=alice@example.com
PIRC_STATE_DIR=/var/lib/pirc-node
PIRC_CONFIG_DIR=/etc/pirc/agent
PIRC_WORKSPACES='[]'
```

Keep the file readable by the node account only (`0600`), and list its directory in `sandbox.filesystem.denyRead` when it sits outside `PIRC_STATE_DIR` ([Sandbox and browser](sandbox-and-browser.md)).

A mode selects its prompt sections; unselected files are not read. Changes to AGENTS.md, roles or mode files apply at the next agent start. The gateway persistently binds one chat node ID to host pots; stop the old node and release its binding in Settings → Devices and hosts (in a browser) before replacing it.

Multiple nodes may share one OS account with distinct IDs and stores. Their private paths are registered automatically; see [same-account isolation](sandbox-and-browser.md#same-account-nodes-and-gateway), including upgrade/restart requirements and the limits for already-running sandboxes.
