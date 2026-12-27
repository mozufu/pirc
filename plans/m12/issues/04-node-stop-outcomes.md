# 04 What a run says after its Node stopped or its agent died

Status: resolved

Blocked by: none

## 1. An orderly stop of the Node marks the run as failed

**Now.** On SIGTERM (a restart or an update) the running run is recorded as `failed`,
"Agent loop crashed: No such file or directory", and tool results that had already
finished are missing from the history. After a crash it is correctly `interrupted`.

**Evidence.** **reproduced**. Test:
[orderly-node-stop.patch](../repro/orderly-node-stop.patch), see the
[list](../repro/README.md).

**Want.** An orderly stop records `interrupted` and keeps every finished tool result and
the text shown so far.

**Done when.** The linked test passes. The Node still stops within its drain limit.

## 2. With a queued message, a stopped run is recorded as succeeded

**Now.** The same orderly stop with a steer or follow-up in the queue leaves the run as
`succeeded` with no reason.

**Evidence.** **reported, seen once**.

**Want.** `interrupted`, as above; the queued message follows "Queued messages are never
lost".

**Done when.** The test above, run with a queued message.

## 3. A killed Node leaves its agent processes running

**Now.** After SIGKILL of the Node its agent process stays. The restarted Node continues
the conversation with a new agent beside the old one.

**Evidence.** **reported, seen once**.

**Want.** An agent ends when its Node is gone, on Linux and macOS, and a starting Node
ends leftovers it can identify as its own.

**Done when.** A test kills the Node and sees the agent end within a few seconds.

## 4. Output full of control characters ends the agent

**Now.** A command that prints many NUL or control characters (a zero-filled file, a tar
of small files) makes the Node end the whole agent. The run is `interrupted` and has no
tool result.

**Evidence.** **reported, reproduced**.

**Want.** The output is bounded after escaping, so the tool returns a shortened result
and the run goes on.

**Done when.** A test prints 1 MiB of NUL and gets a tool result; the agent is still
running.

## 5. Failed and cancelled tool calls fill the tool gate

**Now.** `tool_gate.rs` never removes failed or cancelled calls from `Allowed`. After
256 entries they push out running calls, which are then judged `ended_unasked`.

**Evidence.** **reported, read only**.

**Want.** Every end of a call (finished, failed, cancelled) removes its entry.

**Done when.** A test with 300 failed calls and one running call judges the running one
correctly.

## 6. A missing transcript opens as an empty conversation

**Now.** When `session.jsonl` is missing or empty for a conversation that had content,
it opens blank and a new file is started silently.

**Evidence.** **reported, reproduced**.

**Want.** The conversation says its transcript is missing and names the file. It writes
nothing until the user chooses to go on.

**Done when.** A Node test removes the file and gets a distinct error; a widget test
shows the notice.

## 7. Every used conversation says output was lost after a restart

**Now.** After each Node restart all idle conversations that were used show "Some output
was lost while reconnecting", although nothing was.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** The notice appears only when a run was cut.

**Done when.** A test restarts the Node with one idle and one running conversation; only
the running one has the notice.

## 8. A sandbox that cannot start gives no reason

**Now.** The user sees "Sandbox process identity was not confirmed", and neither the
answer nor the log holds what bubblewrap said.

**Evidence.** **reported, read only**.

**Want.** The log has the filtered output, and the user gets the known causes in words
(missing program, user namespaces off).

**Done when.** A test with a failing sandbox command.

## 9. An over-long folder path answers after 30 seconds

**Now.** Opening a folder with a very long path (about 900 Chinese characters) times out
instead of being refused.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** It is refused at once with "the path is too long".

**Done when.** A test gets the refusal within a second.

## Comments

- 1: the Node now stops its agents before it closes their private transport and
  the link. A run cut by the Node's own stop is `interrupted` ("node restarted").
  Test: `orderly_node_stop`.
- 2: reproduced (`succeeded`, no reason). The stopping Node clears the queue
  before it aborts. Storing the cleared messages belongs to
  [02](02-queued-messages.md): the `clear_queue` answer in `Runner::stop` is
  where they are available.
- 3: an agent ends when its parent is gone, also with its stdin held open
  (`orphaned_agent`). A starting Node ends agent processes it noted itself,
  matched by PID and start time.
- 4: with the default settings 1 MiB of NUL did not end the agent (also not from
  `ptc`). It did with a smaller `PIRC_RPC_MAX_LINE_BYTES`; shell output is now
  bounded by its size once escaped. Test: `control_output`.
- 5: the Gateway forgets an allowed call however it ended.
- 6: the snapshot names the missing file (`transcriptMissing`), no agent starts,
  and `POST /api/sessions/{id}/transcript` goes on without the history. An
  installed program's conversation (Claude Code, Antigravity) goes on with the
  built-in agent then, because the file was what named the program.
- 7: the notice is set only where a run was cut.
- 8: the log has the wrapper's lines without paths, and the user gets the cause.
- 9: on macOS the refusal was already immediate but said the folder must exist;
  it now says the path is too long. The 30 second wait was not reproduced.

Owner checks: a real sandbox failure on a Linux host with user namespaces off;
a SIGKILL of a Node on Linux.
