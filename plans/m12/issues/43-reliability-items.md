# 43 Reliability items of the M9 review

Status: ready-for-agent

Blocked by: none

Moved from `plans/polish.md`, Step 4, items 1 to 6. For the first item see also "Lists
do not get slower as history grows".

## 1. Database work holds no lock while it waits for blocking I/O

**Want.** One slow request does not stop the others.

**Done when.** A test with a slow file operation.

## 2. The Gateway waits for a Node longer than the Node's own drain limit

**Want.** A Node that drains in time is never reported as timed out.

**Done when.** A test with a drain just below the limit.

## 3. A Node's outbound queue to the Gateway is bounded

**Want.** A full queue slows the producer; nothing is dropped silently.

**Done when.** A test with a blocked link measures the queue.

## 4. Deadlines shared between hosts never compare two hosts' clocks

**Want.** Durations are sent, not times.

**Done when.** A test with clocks an hour apart.

## 5. Background sweeps are watched over

**Want.** A sweep that fails is logged and started again with back-off.

**Done when.** A test with a sweep that panics once.

## 6. A new authorization reaches the Node in step with the Gateway's record

**Want.** When the notice fails, the next automatic install is not refused silently.

**Done when.** A test loses the notice.

## 7. A fallback's model stays on the conversation after its run

**Now.** Outside a run `model_ref` still names the fallback until the next run starts.

**Want.** It names the user's choice as soon as the run ends (P105).

**Done when.** A test.

## 8. Seven older routes fail for long host names

**Now.** From 51 characters; 100 are allowed.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** They work.

**Done when.** A test with 100 characters.

## 9. Each Node start adds a temporary folder for good

**Now.** Every agent and Git read mounts one more; in the end no agent starts while the
log says the sandbox works.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** Folders of earlier starts are removed.

**Done when.** A test with 50 starts.

## 10. Two unclear results of commands

**Now.** A command can stay `received` after a failed lease check, and an edit that
loses control says "refused" although the history changed.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** The record says what happened.

**Done when.** Tests for both.
