# Claude Code for Work

[Open work](README.md) · [Behavioral contracts](../docs/architecture/contracts.md) · [Sandbox and browser](../docs/deploy/sandbox-and-browser.md)

Steps 1 to 6 below are built. The owner's trial (step 7) and the macOS steps 8 and 9
are open, and the switch is not released before step 7. pirc runs the user's own,
unmodified Claude Code for a Work conversation, on a Node. It is not a model behind
pirc's agent loop: Claude Code runs its own loop and tools, pirc starts it, shows
the run and turns its permission prompts into pirc approval cards.

## Decided by the owner

- Work only in the first version. Pots do not use it.
- In Settings, model providers, a switch "Run Claude Code". When it is switched on, pirc
  checks whether the machine has a Claude Code that can run `claude -p`. If not, it
  says to install it and sign in there.
- pirc never offers the sign-in, and never reads, receives or stores its
  credentials. It starts the installed program as published.

Decided on 2026-12-24:

1. **Platforms.** Linux first; macOS follows. Each Mac is turned on by hand on that
   Node, separately from the switch, with a text that names the keychain, because its
   sandbox addition reaches further (see Security).
2. **Sandbox additions.** Accepted for these conversations only: on Linux the one
   credential file, on macOS the keychain folder behind that per-Node opt-in.
3. **Commercial Terms.** Accepted by the owner for pirc. The switch links to them.
   Before a public release the owner asks Anthropic whether a self-hosted client needs
   anything more.
4. **Name.** The switch reads "Run Claude Code", with the line "pirc starts the Claude
   Code you installed and signed in to on a node."
5. **Usage.** Shown in the conversation. Not in the usage ledger and not under pirc
   budgets in the first version.
6. **Approval modes.** "Ask" and "full access" only.
7. **Model.** Claude Code's own default. No list in pirc.
8. **Project settings.** Never loaded: no project settings, hooks or MCP servers. Only
   `AGENTS.md` and `CLAUDE.md` are passed, as appended instructions.
9. **A key in the Node's environment.** Passed on, and the run says that it used a key.
10. **Minimum version.** 2.1.354, lowered only after testing.

## Anthropic's terms

From [Legal and compliance](https://code.claude.com/docs/en/legal-and-compliance)
and the [Agent SDK overview](https://code.claude.com/docs/en/agent-sdk/overview),
read on 2026-12-23. Stated here without judging how they apply to pirc.

Two limits:

- Running Claude Code in a product or service requires agreeing to Anthropic's
  Commercial Terms of Service, unless Anthropic has agreed otherwise.
- Third-party products may not offer claude.ai login or rate limits without
  approval.

Related conditions on the same pages:

- The binary must not be modified, and no authentication method built into it may be
  removed, disabled or restricted.
- A product may not pay for, resell or intermediate Claude usage. Each end user
  authenticates with their own credential, and sign-in to a Claude account completes
  through Anthropic's own flow.
- The page says it does not prevent an end user from signing in to the unmodified
  binary with their own subscription, including where a platform hosts Claude Code.
- "Claude Code" may be named in plain text to say that a product runs it. It may not
  be part of the product's own feature or product name, and nothing may suggest that
  Anthropic built, endorses or partners with the product.
- Advertised plan limits assume ordinary, individual usage.

## What works

Evidence: **measured** (run with Claude Code 2.1.354 on macOS, a small model, a
scratch repository), **read** (Anthropic's documentation or pirc's code), **not
tested**.

### Protocol

| Behaviour                                                                                                                        | Evidence |
| -------------------------------------------------------------------------------------------------------------------------------- | -------- |
| One process takes several user turns with `--input-format stream-json --output-format stream-json`, and streams partial messages | Measured |
| `--permission-prompt-tool` sends `tool_name`, `input`, `tool_use_id` to a local MCP server; allow and deny are obeyed            | Measured |
| `AskUserQuestion` arrives at the same tool; answers go back in `updatedInput.answers`                                            | Measured |
| `--tools` limits the built-in tools to the ones named                                                                            | Measured |
| A denied call is listed in the result's `permission_denials`                                                                     | Measured |
| A `control_request` of subtype `interrupt` stops a running tool; the process takes the next turn                                 | Measured |
| The same request is documented only as the Agent SDK's `interrupt()`, not for direct CLI use                                     | Read     |
| `SIGINT` ends a turn; `SIGTERM` leaves it unfinished and exits 143                                                               | Read     |
| After `SIGKILL` during a shell command, `--resume` continues the same session and knows the call did not finish                  | Measured |
| After `SIGKILL`, the shell command keeps running in a process group of its own                                                   | Measured |
| `--session-id` sets the session id; `--resume` needs the transcript under `~/.claude/projects/`                                  | Measured |
| Transcripts and file snapshots are swept after `cleanupPeriodDays` (30 by default)                                               | Read     |

### Which calls ask

With no settings loaded and `--permission-mode default`, a read outside the working
directory (by `Read` or by `cat`), a file write and `touch` asked; `sleep` did not
(measured). Claude Code runs a built-in set of read-only commands, and reads inside
the working directory, without asking (read). Approval cards therefore cover what
Claude Code asks about, not every call. The OS sandbox is the boundary.

### Project settings

| Arrangement                                | Project hook | Project `env` | `.mcp.json` server | `CLAUDE.md` | Sign-in works |
| ------------------------------------------ | ------------ | ------------- | ------------------ | ----------- | ------------- |
| `--setting-sources project,local`          | ran          | applied       | started            | followed    | yes           |
| `--setting-sources "" --strict-mcp-config` | not run      | not applied   | not started        | not loaded  | yes           |

Measured, in a folder never trusted. Project `permissions.allow` rules were ignored
in the first arrangement, with a warning. `--strict-mcp-config` loads only the
servers given with `--mcp-config` (read). `--bare` does not use the subscription
sign-in and is announced as the future default of `-p` (read).

### Results, usage and failures

- Each turn ends with a `result` record: `usage` (tokens of that turn),
  `total_cost_usd` and `modelUsage` (running totals of the process), `num_turns`, `duration_ms`,
  `terminal_reason`, `permission_denials`. The cost is Claude Code's own estimate,
  not a bill (measured). A resumed session reports the whole conversation's cost,
  and the estimate is documented as one (read).
- `rate_limit_event` carries a status, the limit's type and its reset time
  (measured).
- Plan limit reached: status `rejected`, a result with `is_error`, `api_error_status`
  429 and `api_error` `usage_limit_reached`, exit code 1 (measured).
- Not signed in: assistant error `authentication_failed`, result `api_error`
  `no_credential`, exit code 1. `claude auth status` exits 1 with `loggedIn` false,
  and 0 with `loggedIn` true when signed in (measured).
- Missing program: the spawn fails.
- An interrupted turn ends with subtype `error_during_execution` and
  `terminal_reason` `aborted_tools` (measured).

### Inside pirc's sandbox (macOS)

Measured with the sandbox a Node builds, including its list of closed credential
stores, started by a throwaway test instead of a running Node.

| Arrangement                                                            | Result                                               | Evidence |
| ---------------------------------------------------------------------- | ---------------------------------------------------- | -------- |
| The agent sandbox as it is                                             | Starts; reports not signed in; `~/.claude` read-only | Measured |
| Plus reading `~/Library/Keychains`                                     | Reports signed in                                    | Measured |
| Plus network to `api.anthropic.com:443`                                | A run works, with the permission tool                | Measured |
| Without a writable transcript directory                                | The run succeeds, no transcript, so no resume        | Measured |
| Plus writing only this folder's directory under `~/.claude/projects/`  | Transcript saved and resumed                         | Measured |
| Claude Code's own Bash sandbox inside pirc's (a nested `sandbox-exec`) | Refused by the OS                                    | Measured |

Not tested: Linux (bubblewrap) in any arrangement, renewing an expired sign-in inside
the sandbox, an update of Claude Code between two turns, subagents, images,
compaction, a user message sent while a turn runs, and the permission server over a
Unix socket.

## Design

### One recommended arrangement

A Node program speaks the agent's existing RPC to the runner and drives Claude Code
behind it: `pirc-node claude`, started where `pirc-node agent` is today, **inside the
same native sandbox**.

```text
runner  <-- pirc RPC (JSONL) -->  pirc-node claude  <-- stream-json -->  claude -p
                                        ^                                   |
                                        +-- Unix socket -- permission MCP <-+
```

Why: the runner, the snapshot, approvals, checkpoints and the clients keep one
protocol; the sandbox policy stays enforced by pirc (contract 1); Claude Code stays
unmodified; no `NODE_PROTOCOL_VERSION` change.

Rejected:

- Claude Code outside pirc's sandbox. Its own sandbox covers shell commands only and
  its documentation says it is not a security boundary.
- The Agent SDK. It needs a JavaScript or Python runtime on the Node, and its own
  page asks for API key authentication.
- A provider behind pirc's loop. The owner excluded it, and it would need the
  credentials.

The command line:

```text
claude -p --input-format stream-json --output-format stream-json --verbose
  --include-partial-messages --replay-user-messages
  --setting-sources "" --strict-mcp-config --mcp-config <pirc's permission server>
  --permission-prompt-tool mcp__pirc__approve --permission-mode default
  --tools Bash,Read,Edit,Write,NotebookEdit,AskUserQuestion
  --append-system-prompt-file <instructions>
  --session-id <uuid>   (later: --resume <uuid>)
```

Never `--bare`, never a mode that skips permissions. The other tools of this version
(schedules, remote triggers, notifications, messages to other sessions, plugins) stay
off, because they act outside what pirc shows and approves.

Since no setting source is loaded, `CLAUDE.md` is not either. The adapter passes the
repository's `AGENTS.md` and `CLAUDE.md` as appended instructions, fenced as
repository content. Managed settings of an organization still apply.

The MCP configuration and the instruction file sit where the sandbox can read and not
write, like the session directory, so a tool cannot change what the next start gets.

### Detection and its states

Per Node, on request, run with the sandbox policy a conversation would get, because
the sandbox decides whether the sign-in is reachable.

| State         | How it is found                                                | What the app says                              |
| ------------- | -------------------------------------------------------------- | ---------------------------------------------- |
| Node too old  | The status route answers 404                                   | Update this node                               |
| Not installed | No `claude` on the node's `PATH` or at the configured path     | Install Claude Code on this node               |
| Too old       | `claude --version` below the minimum (2.1.354, the tested one) | Update Claude Code on this node                |
| Not signed in | `claude auth status` exits non-zero or `loggedIn` is false     | Open a terminal on this node and sign in there |
| Ready         | Otherwise                                                      | Ready on this node                             |

pirc reads the exit code and `loggedIn` only, never the other fields. It does not
install, update or sign in. A sign-in that stopped being valid shows as a failed run
with the same "sign in there" text.

### The switch and what is stored

Settings, model providers, apart from the provider list: the switch, then one line
per Node with its state and a "Check again" button.

Stored by the Gateway: one flag, in a file of its own beside the backend settings.
`settings.json` refuses unknown fields, so a field there would stop an older Gateway
after a rollback. Nothing else is stored: no path, account or credential. The
optional path of the program is Node configuration.

### How a conversation chooses it

The new conversation's model picker shows a group "Claude Code" when the switch is on
and the folder's Node is ready. Choosing it sends the model reference
`claude-code/default`. The Gateway admits it only then, and only for a Work
conversation: not for pots, schedules or delegated work. It is never part of the
model catalog, so nothing else can send requests to it.

The adapter records the reference as the conversation's model entry in pirc's session
file, with Claude Code's session id. The Node starts the adapter for a session that
records it. The choice is fixed for the conversation. An older Node that opens such a
session shows its history and refuses to run it with "Unknown model", because a
recorded model is never replaced (read; a test must pin it).

### Events, approvals, stop and resume

| Claude Code                                  | pirc                                                             |
| -------------------------------------------- | ---------------------------------------------------------------- |
| A user turn written to stdin                 | `agent_start`, `turn_start`                                      |
| `stream_event` text, thinking, tool input    | `message_start`, `message_update`, `message_end`                 |
| `tool_use`, `tool_result`                    | `tool_execution_start`, `tool_execution_end`, pirc's names       |
| `result`                                     | `turn_end`, `agent_settled`; an error result ends the run failed |
| `system/api_retry`                           | `auto_retry_start`                                               |
| `rate_limit_event`                           | A notice; on `rejected`, the run fails with the reset time       |
| Permission server call                       | An approval card (`extension_ui_request` select)                 |
| Permission server call for `AskUserQuestion` | A question card per question                                     |

- The adapter writes the pirc session file from these events, so history, search,
  unread marks and offline reading work unchanged.
- A card is made only for a `tool_use_id` seen on Claude Code's own stream, once.
  Any process in the sandbox can reach the socket, and must not be able to invent a
  card.
- Before it allows a call that may write, the adapter takes the Node's write lease,
  as the agent does.
- Approval modes: "ask" (every prompt is a card) and "full access" (the adapter
  allows each prompt after the lease and the deny list). "Auto" needs pirc's
  classifier and is not offered.
- A message sent during a run is queued and sent after the result. Steering is not
  offered.
- Stop: the interrupt request, then `SIGINT`, `SIGTERM` and `SIGKILL` with the
  runner's grace periods. The adapter records the process groups Claude Code's shell
  starts and ends them; the Node's process scope must cover them, checked on both
  platforms.
- Resume: `--resume` with the recorded id. If the transcript is gone (swept, or
  deleted by the user), the conversation says so and starts a new Claude Code session
  only when the user confirms. pirc's own history stays.
- Checkpoints: the Node captures on `agent_start` and `tool_execution_start`, so they
  work from the adapter's events (read; not tested). Claude Code's own rewind is not
  offered.
- Usage: tokens and Claude Code's cost estimate are shown in the conversation,
  labelled as its estimate. The usage ledger records requests that pass through the
  Gateway, and these do not.
- Limits: Claude Code's plan or key limits apply. pirc budgets do not. pirc never
  switches to another model or provider when a limit is reached.

### What does not apply

Model providers, fallback and thinking level; pots; schedules; pirc's subagents and
teammates; `ptc`, the pirc browser, `web_search` and `web_fetch`; memory and
`recall`; handoff and compaction (Claude Code does its own); goals and todo; roles,
pirc hooks and skills; side questions; recap; `sandbox_allow_domains` and
`unsandboxed_bash`.

The conversation shows a "Claude Code" chip where the model chip is, hides the
controls that do not apply instead of disabling them one by one, and says once:
"This conversation runs your own Claude Code on {node}. Some pirc tools are not
available in it."

## Security

### Sandbox

Claude Code runs in the native sandbox, with these additions for its conversations
only. The owner accepted them on 2026-12-24, on macOS behind the per-Node opt-in.

| Addition                                                   | Why                | What it also opens to its tools                                 |
| ---------------------------------------------------------- | ------------------ | --------------------------------------------------------------- |
| macOS: read `~/Library/Keychains`                          | Its sign-in        | Other login keychain items, as far as each item's access allows |
| Linux: read `~/.claude/.credentials.json` (protected path) | Its sign-in        | That file                                                       |
| Write this folder's directory under `~/.claude/projects/`  | Transcript, resume | Earlier transcripts of the same folder                          |
| Network `api.anthropic.com:443`                            | Its model requests | One more host                                                   |
| The permission server's Unix socket                        | Approval cards     | Nothing beyond asking                                           |

**Its tools run in the same sandbox as Claude Code, so they can reach what it can
reach of its own sign-in.** A shell started in this sandbox saw Claude Code as signed
in (measured). Reading the secret itself was not tried. The permission rules
`Read(~/.claude/.credentials.json)` and `Read(~/Library/Keychains/**)`, passed with
`--settings`, narrow the built-in tools but are not a boundary (not tested). Keeping
the credential from the tools would need Claude Code and its tools in two sandboxes,
which it does not offer.

A renewed sign-in may need writing where the credential is kept. This is not tested
and must be before release: a renewal that cannot be saved could end the user's
sign-in.

The network otherwise follows an ordinary Work session, and the Node's own state,
other sessions and other credential stores stay closed.

### Environment

Passed: what the sandbox sets (proxy, temporary and cache directories), `HOME`,
`USER`, `LOGNAME`, `PATH`, `LANG`, the Node's `env` entries, `CLAUDE_CONFIG_DIR`, and
the variables that select a credential or provider (`ANTHROPIC_*`,
`CLAUDE_CODE_OAUTH_TOKEN`, `CLAUDE_CODE_USE_*`) when the Node's operator set them.
pirc passes these unchanged and stores none; removing them would restrict an
authentication method. An `ANTHROPIC_API_KEY` in the environment takes precedence
over the sign-in (read), so the app says when a run used a key (`apiKeySource` of the
first record).

Removed: every `PIRC_*` secret, and the variables of another Claude Code session
(`CLAUDECODE`, `CLAUDE_CODE_MESSAGING_*`, `CLAUDE_CODE_SESSION_ID`).

Set: `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`, `ENABLE_CLAUDEAI_MCP_SERVERS=false`,
`DISABLE_AUTOUPDATER=1` for this process (the sandbox cannot write the program; the
user updates it as usual).

Claude Code's shell tool sources a snapshot of the account's shell set-up that it
keeps under `~/.claude` (measured), so variables exported in shell start-up files
may reach its commands (not tested).

## Older versions

- Older Node: no status route, shown as "update this node". It cannot start these
  conversations, and refuses to continue one (above).
- Older Gateway: no switch and no capability; a newer Node does nothing new.
- Older app or web page: no switch and no picker group. A running conversation shows
  as an ordinary one, and its approval cards work, because the events are the usual
  ones. Controls that do not apply answer with an error.
- Rollback: the flag file is ignored by older versions.

## Protocol and storage

- `API_VERSION`: unchanged. New routes and `features.claudeCode` in
  `GET /api/capabilities` are additions.
- `NODE_PROTOCOL_VERSION`: unchanged. The status query is a new Node route behind the
  existing request forwarding.
- Database: unchanged.
- New: the flag file, the `claude-code/default` session record, and
  the sandbox additions.

## Wording

- Plain text only: "Runs your own Claude Code", "Sign in to Claude Code on this
  node".
- No Claude or Anthropic logo, mark, colour scheme or art.
- No "powered by", "official", "partner" or anything that suggests Anthropic built or
  endorses pirc. "Claude Code" is not part of a pirc product or feature name.
- Never "sign in with Claude" or any offer of plan usage.

## Steps

No test calls the real program; a fake `claude` replays hand-written stream records.

First Linux:

1. Node: detection and the status route. Check: each state, with the fake program.
2. Node: the adapter. Check: the event table, approvals, questions, stop, resume, a
   killed process, a lost transcript, a session file an older agent refuses.
3. Linux sandbox additions. Check: present for these conversations only; every other
   session's profile unchanged.
4. Gateway: the flag, routes, capability and admission. Check: refused for pots,
   schedules, delegated work, switch off and Node not ready; an older Node reads as
   too old. A macOS Node reads as "not supported yet" until step 8.
5. App: switch, states, picker group, chip, hidden controls, both ARB files. Check:
   widget tests and goldens, dropdowns and sheets open.
6. Docs: a guide, the sandbox page and the changelog.
7. Trial by the owner with their own Claude Code on a Linux Node, including renewing a
   sign-in inside the sandbox and ending shell processes. Check: the table of evidence
   extended. The switch is not released before this.

Then macOS:

8. The per-Node opt-in, the keychain addition and its text. Check: as step 3, and off
   by default on every Mac.
9. Trial by the owner on a Mac, as step 7.

## Watch

- `--bare` becoming the default of `-p` would stop the subscription sign-in. No flag
  that turns it off is documented today.
- The interrupt request and the transcript directory's naming are not a stable
  command-line interface. The adapter checks `capabilities` in the first record and
  fails plainly when one is missing.
- The transcript sweep runs with the retention setting Claude Code can determine.
  Check what it does when no user settings are loaded; the sandbox limits its writes
  to this folder's directory.
