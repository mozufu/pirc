# 43 Reliability items of the M9 review

Status: resolved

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

## Comments

1. Attachment publication, verification and cleanup now run outside the database
   lock. Uploads share a directory lock that excludes cleanup across processes;
   acceptance and transfer recheck the caller and draft after reading. Tests held
   cleanup and verification on a slow disk while a new draft or cancellation
   completed. Both timed out before the change.
2. The Gateway allows 40 seconds for an execution-fence drain. With a paused
   clock, a 29.9-second drain and 400 ms round trip used to return 504 and now
   succeed. Other requests keep their existing timeout.
3. Bulk output and ordinary replies wait at 4 MiB. Ordinary frames share a
   32 MiB ceiling, including simultaneous senders and output during shutdown.
   A synchronous sender that cannot wait gets an explicit failure and the
   Node logs it. Snapshot chunks keep their separate limit. Blocked-link tests
   cover agent and terminal output, response ordering, retry and disconnect.
4. Operation grants and renewals carry `authorityTtlMs`; questions and leases
   carry `expiresInMs`. The receiving host counts from its own clock. Tests
   offset the clocks by an hour. Older peers keep the previous behaviour.
   The duration does not account for transit time. Device clocks on live
   events were not tested.
5. Periodic Gateway workers log a panic and restart with exponential backoff
   from one second to one minute. A paused-clock test panics once and returns
   normally on the second pass; a normal return stops the worker.
6. If a Node refuses an automatic install because it lacks the current
   authority, the Gateway revokes that revision and asks for reauthorization.
   A refusal that overtakes the notice can trigger one more revision. Tests
   cover both orderings. The status changes when the install is attempted.
7. Not reproduced. Since `04bedc9e0`, `model_ref` keeps the selected model and
   `run_model` is cleared before `agent_settled`. The new failed-fallback case
   passed without a product change, as did the existing successful cases.
8. All seven workspace routes accept two 100-character IDs separated by an
   encoded colon. The test covers their path gate, not each handler.
9. A Node retires its earlier temporary parents under its current temporary
   root after ending leftover processes. The 50-start test exercises directory
   creation and registry cleanup, not 50 daemon launches. Parents that cannot
   be removed stay registered.
10. A lease failure before dispatch records rejection. An edit or branch switch
    that changed history but could not continue records `outcome_unknown`
    with an explanation. Tests cover lost control and failed restart.

On macOS, the Gateway, agent and config suites and Node unit tests passed.
Two Node integration tests still need Linux confirmation: the two spellings
of a directory on a case-sensitive filesystem and the bridge launch guard
(three-second timeout here). Check Node-link conformance on Linux, including
`node_link_side` question and lease fields. No snapshots were recorded locally.
