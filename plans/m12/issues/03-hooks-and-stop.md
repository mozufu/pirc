# 03 Hooks cannot block Stop or outlive their time limit

Status: resolved

Blocked by: none

## 1. A hook that leaves a background process holding its output blocks everything

**Now.** When a hook has exited but a process it started still holds its output,
`timeoutMs` does not apply. A `sessionStart` hook like that makes the conversation
unusable.

**Evidence.** **reported, reproduced**.

**Want.** The time limit covers the whole hook, its output included. When it passes, the
hook's process group is ended and the hook counts as failed.

**Done when.** Tests with a hook that leaves `sleep` holding stdout, for `sessionStart`,
`beforeTool` and `afterTool`: each ends within the limit.

## 2. Stop waits for a running `beforeTool` or `afterTool` hook

**Now.** Stop during such a hook takes effect only when the hook ends, by default up to
10 s and by configuration up to 600 s.

**Evidence.** **reported, reproduced**.

**Want.** Stop ends the hook at once.

**Done when.** A test stops during a 60 s hook and the run ends within a second.

## Out of scope

- What a hook may change or block.

## Comments

1. The time limit covers input, output and exit. A hook past it is killed with its
   process group and its output is not used, whatever exit code it had. A process that
   left the group and still holds the output is no longer waited for.
2. Stop drops a running `beforeTool` or `afterTool` hook, which kills its processes.
   A `beforePrompt` hook of a queued message admitted during a run is not covered by
   this ticket.
