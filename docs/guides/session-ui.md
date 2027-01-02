# Session navigation and activity

[User guides](README.md) · [All documentation](../README.md)

Shared web/Android behavior from the completed UI redesign of 2026-09-29, implemented in `4ce2c40`, `4a3e46f` and `ea76001`. The original design source was `遠端助手UI設計改進.zip` (`pirc Redesign.dc.html`, options 2a–2d); mock screenshots were local `.pirc/tmp/ui/` artifacts, not product requirements.

## Chat, Work, and Needs you

Chat contains pots and their threads. Work contains sessions in repository or scratch workspaces, listed by device, with sessions grouped as Needs you, Running and Recent; panels and settings follow each mode's capabilities. **Add workspace** picks a device, then one of the modes it accepts when there is more than one, and asks for a path only for modes that work in a directory. Desktop web has a remembered Chat/Work sidebar switch (only Work without a chat node); phones use bottom tabs Chat / Work / Schedules / Settings. Work shows a Needs-you badge. Android opens on Chat; web phones open the list unless a session URL is selected, and sessions have a back action.

Needs you collects waiting sessions (Reply), missed schedules (Allow & run / Dismiss), and memory proposals (Approve / Reject, with text opening memory settings). Schedule proposals appear as sessions waiting for Reply: approving them directly from the inbox would require the control lease. It is not a separate Settings badge inbox.

Recent places pinned sessions first, has Show done and workspace filtering, and folds repeated runs of one schedule into an expandable row. Work's desktop footer links Schedules and Settings. Schedules are a main page rather than a Settings subpage, and have their own phone tab. A schedule targeting Chat still produces a chat; schedule management is reached from Work.

Scheduled sessions carry a clock/origin indicator and a header link to their schedule. Delegated sessions carry their own origin indicator and link to the initiating chat. Chat headers omit jobs and the control pill.

## Approval mode

Open the panels of a conversation and tap the gear for **Work settings** to change how much the agent may do without asking. By default the message box shows the shield only while the conversation is in full access; **Settings > General > Approval mode in the message box** can show it always or never.

## Stop and waiting messages

Send and **Stop** share one button. Type something and it is Send; clear the box while work or a reply is running and it is Stop.

While a Work conversation is running, tapping **Send** (or Enter) steers the current turn. **Settings > General > Send while it is working** can make it queue instead. Claude Code and Antigravity conversations always queue. To choose for one message, hold **Send**, drag up to **Steer** or **Queue** and let go; letting go on the button or elsewhere sends nothing. With a mouse or keyboard, right click the button or press Shift+F10 on it, then choose.

A message sent while a Work conversation is running waits in a queue above the composer. Tap the queue to see it:

- **Send now** hands that message to the agent at once. Claude Code and Antigravity take a queued message only after their answer, so they have no such button.
- **Remove** takes one message back into the composer, and **Clear queue** takes all of them.

After **Stop**, nothing starts until you send a message or resume the goal. The messages that were still waiting go back into the composer.

A message that was still waiting when its agent went away, for example when the node restarted, is not run. It is listed as not sent, above the composer, until you put it back (with its attachments) or remove it.

## Removing a Work workspace (web)

Open the workspace by clicking its name under **Work**, choose its **Settings** tab, then **Remove workspace…**. The confirmation explains what is retained before anything changes.

Removal unregisters the workspace from the gateway’s lists, including its sessions, and pauses its active schedules. It does **not** delete repository files, session transcripts, uploads or memories on the node. Project links are retained and report the workspace as removed. A durable gateway marker keeps it hidden across node reconnects, restarts and configuration-based announcements. The gateway fences new commands, then asks the node, which checks its own state and archives the workspace so that it no longer takes one of its 200 places ([Archiving a workspace](../deploy/node.md#archiving-a-workspace)). A refusal rolls the temporary fence back. When the node is away the workspace is hidden at once and archived when the node returns; if something runs there then, the gateway asks again until it has ended.

An active run, a pending question, a write lease, an open terminal, a running command or a schedule run prevents removal; stop that work first. A workspace containing another user’s sessions or schedules cannot be removed.

To restore a directory workspace, use **Add workspace** on the same device with the same directory and mode. Its original identity, name and history are retained; paused schedules stay paused until you resume them. A per-session Work workspace has no directory-based restore shortcut: adding another creates a new workspace. Only paths eligible for **Add workspace** can be restored there: configured paths outside the device’s home directory currently have no UI restore. Retained data is not erased or purged by removal.

API (`features.workspaceRemoval`): authenticated `DELETE /api/workspaces/:id` returns `204` on success (including retries by the same user), `202 { "waiting": true }` when the device is away and archives the workspace once it is back, `403` for another user’s data, `400` for a chat workspace, and `409` while a removal is in progress, for a workspace of `PIRC_WORKSPACES` (`workspace_configured`) or while something runs: `workspace_conversation_running`, `workspace_terminal_running`, `workspace_command_running` or `workspace_changing`. `waitingRemovals` of a node in `GET /api/nodes` counts what it still has to archive. A node before archiving is asked whether the workspace is idle and goes on counting it; one without that question either fails closed with `502`. Adding an existing directory restores it only if it was explicitly removed; ordinary duplicate registration remains a conflict.

## Writes and run cards

Blocked writes fail immediately: they are not queued or retried. A sidebar lock marks only a lease holder, not the blocked session. The failed tool card names and links to the holder. There is no waiting-for-write-lease subtitle or composer lease banner; the broker's authority/coordination policy remains unchanged by these UI affordances.

Web run cards fold two or more consecutive tool-only turns, or one message with at least two tools. Collapsed cards show a generic title, count, duration, file chips and status; failures start expanded. Android also provides run cards and write-block/origin links. Model-written card titles from the mock were not implemented. Rows do not show a two-line current-tool preview because the list API supplies no preview text.

## Editing messages and conversation versions

Web and Android support editing your own messages in both Chat and Work. Once a session is idle and you hold control, choose **Edit message**, change the text, then **Save and regenerate**. Cancel leaves the conversation unchanged; a failed save keeps the draft available for correction or retry. Existing image attachments are retained.

Saving creates a new conversation version at that message and asks the assistant to answer the revised text. It does not overwrite the original message or its replies. Use the previous/next version buttons beside a user message to return to another version and its latest continuation. Switching versions does not make a model request, and the selected conversation survives reconnects and runner restarts.

Only the selected version's conversation context is used for subsequent replies. Editing and switching are unavailable during active runs or pending work, or without session control. **Neither operation undoes tool effects**: files, shell commands, external actions, and shared memory already changed by the agent remain changed. In coding sessions, review the working tree before regenerating a request that may repeat an operation.

## Activity transport

The redesign introduced node protocol 7 activity messages:

```ts
{ sessions: [{ id, run?, writeLease? }] }
```

Each message lists every session with an open run (queued, running, waiting_input or stopping) or a write lease. Nodes publish after registration and coalesce run/lease change notifications within 100 ms (`GatewayDatabase.onRunsChanged`, `WriteBroker.onChange`). The daemon holds this node activity in memory and clears it on disconnect; its own run table does not establish live state for node sessions.

`GET /api/sessions` exposes live `runStatus`, lease-holder `writeLease`, and `origin` from schedule records:

- schedule: `{kind:'schedule', scheduleId, title, dueAt}`;

The events WebSocket opt-in `sessions=1` emits `sessions_changed` outside a session's event sequence when runs, leases or session names change. Web uses these updates while a session is open, plus a 60-second poll. Android's recorded implementation polls. The regression anchor is the `event_stream` conformance test in `crates/pirc-conformance/tests/events.rs` (snapshot `events__event_stream.snap`); pure web work/grouping helpers and Android Work helpers have corresponding unit tests. This documentation migration does not itself establish fresh runtime validation.

## Scope and remaining work

The mock's overlapping file pane and competing composer designs were historical design questions, not outstanding product tasks. Current mobile gaps belong to the [mobile follow-ups](../development/historical-records.md#retired-plans-2026-11-24); platform validation and Android distribution/polish decisions belong to the [backlog](../../plans/README.md). This reference preserves built behavior and known design deviations without authorizing new UI work.
