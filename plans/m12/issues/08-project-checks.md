# 08 Check results belong to the run they are shown on

Status: resolved

Blocked by: none

P79 stays: the Node runs the project's checks after a succeeded run.

## 1. Cancelled checks still run, during the next run or after Stop

**Now.** A round waiting for `command_lock` can be cancelled by a new message or a stop,
but `run_checks` does not look at `checks_cancelled` after it gets the lock. The
commands then run while the new run changes the same files.

**Evidence.** **reported, seen once**.

**Want.** The cancellation is checked after the lock is taken and before a command
starts, on both paths (`dispatch_command` and `agent_start`).

**Done when.** A test cancels while the lock is held and no command starts.

## 2. The reason of a cancelled round is wrong

**Now.** Refusing a second round erases the reason of the first, and editing a message
gives "could not run" instead of "a new run started".

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** Each round keeps its own first reason.

**Done when.** Tests for both.

## 3. A process left behind keeps the round at "Checking"

**Now.** A check that leaves a process in its own session holding the output passes its
time limit and never ends. One that exited 0 and left a child is recorded as timed out.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** The limit ends the round whatever is left. A main process that exited 0 in
time counts as passed.

**Done when.** Tests for both.

## 4. Counts are too low when output is cut or a test binary dies

**Now.** `cargo test 2>&1 | tail -n N` cuts summaries, and `--no-fail-fast` loses one
when a binary crashes; the sum of what is left is shown as the total.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** When the output cannot be complete, no counts are shown (P79: numbers are
never invented).

**Done when.** Parser tests for both outputs show no counts.

## 5. Another conversation changes the files while checks run

**Now.** Checks of one run and edits of another conversation in the same folder overlap,
so the result fits neither.

**Evidence.** **reported, read only**.

**Want.** The round notes that the workspace changed while it ran and its outcome is
`unverified`, with that reason.

**Done when.** A test edits a file from a second conversation during a check.

## 6. Rounds that go missing or hide each other

**Now.** Very short runs can have no round. A round whose `202` was lost never takes its
result, a run that ends as the link breaks has none, and a refused automatic round hides
an earlier manual one. A link lost for a few seconds kills the running checks.

**Evidence.** **reported, read only**.

**Want.** Every succeeded run has a round or a stated reason and "Check again". Checks
go on through a short disconnect and report afterwards.

**Done when.** A test for each.

## 7. Running checks cannot be stopped and are not seen by updates

**Now.** Stop is shown only while the run is active. "Update when idle" does not count
running checks as work.

**Evidence.** **reported, read only**.

**Want.** Stop also ends running checks; a waiting update waits for them.

**Done when.** A widget test for the button and an updater test for the wait.

## Comments

1. Fixed. A stopped round is not started after the wait for the command lock.
2. Fixed. A refused second round leaves the first reason; an edit stops the round
   before it restarts the agent.
3. A check is over when its command exits (2 seconds more for what it left). The
   case of a detached process outlasting the time limit was already bounded; a test
   now covers it for checks.
4. Fixed. A piped runner (`tee` excepted) and a `cargo test` binary without its
   summary give no counts.
5. Fixed for another conversation's `edit` and `write` (they take the write lease).
   Changes made by another conversation's shell commands are not seen.
6. A run too short for activity reports is checked from its `agent_settled` event; a
   run without a round says `not_checked` and offers to check; a lost acceptance
   takes the later report; a run with a round gets no automatic one; the Node sends
   each session's last report again when it registers.
7. Stop is offered and ends the round; an update waits for rounds under way, and
   Check again is refused while it drains.

For the owner: try Stop during a long check on a real host, and a short network cut
while a check runs.
