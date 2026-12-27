# 03 Hooks cannot block Stop or outlive their time limit

Status: ready-for-agent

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
