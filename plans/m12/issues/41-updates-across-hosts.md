# 41 An update across hosts ends in one known state

Status: resolved

Blocked by: none

Decision: P87. Between the backup and the end of an update the Gateway takes no writes
and the app shows "Updating". Before starting, disk space and the presence of the needed
hosts are checked again. Running answers get up to 10 minutes. After a manual return to
an older version nothing updates by itself until the next approval. Only a host that has
not confirmed its rollback stays locked.

A change to what participants and coordinator say to each other stays inside `body` of
the updater envelope (P69) and must work with a participant of `0.11.0-alpha.1`.

## 1. The Gateway opens for work before the node host has rolled back

**Now.** The coordinator records `rolled_back` when its own host is back. Work done on
the node after that is lost when the node restores its snapshot: new conversations stay
in the list and answer 404. A node host that cannot go back is not shown; the page says
"Rolled back".

**Evidence.** **reported, reproduced twice**.

**Want.** The locked host takes no work until it confirms. The others work. The page
names each host and its state.

**Done when.** Tests with a participant that is away, slow or fails to restore.

**Owner checks.** D2 of the M11 list (participants on two hosts).

## 2. Writes accepted between the backup and a rollback disappear

**Now.** Messages to pots, schedules and settings are still taken after the snapshot.

**Evidence.** **reported, read only**.

**Want.** They are refused with "Updating", and the app keeps the text and tries again
afterwards.

**Done when.** A test writes in each phase; nothing accepted is lost.

## 3. A host stays "swapping" after a cancelled update

**Now.** It had made its backup when the plan was ended. Every later update waits 5
minutes and stops, and repairing by hand restores the old snapshot over newer work.

**Evidence.** **read**.

**Want.** Ending a plan before the swap leaves the host as it was and drops the backup.

**Done when.** Tests for both ways to get there.

## 4. A node host does not finish a rollback or a restart after an interruption

**Now.** The Node stays stopped until someone comes. If the updater is cut between
recording and asking for the restart, the update counts as done with the old version
running. A participant that is restoring reports `swapped`.

**Evidence.** mixed: **reported, reproduced twice**; **reported, read only**.

**Want.** The participant goes on by itself after its start and reports what it is
doing.

**Done when.** Tests that end it at each step.

## 5. A version just taken back is installed again after about 20 seconds

**Evidence.** **reported, reproduced twice**.

**Want.** A manual return counts as the last word (P87).

**Done when.** A test with two hosts.

## 6. Hosts left out, then restarted without waiting

**Now.** After an expired plan was approved again, during a download longer than 90 s,
or after a restart of the coordinator, a present host is left out; it updates later by
itself and restarts at once, in the middle of answers.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** A host that is preparing counts as present. Catching up waits for answers too,
up to 10 minutes.

**Done when.** A test for each.

## 7. An update that changes the protocol starts without a needed host

**Now.** Hosts are checked when the plan is approved, not when it starts. A present host
of a version that does not fit is not considered.

**Evidence.** **reported, read only**.

**Want.** Both are checked again at the start. If one is missing, the plan waits and
says for which.

**Done when.** Tests for both.

## 8. Catching up fails over and over

**Now.** Every ten seconds or so the host downloads, stops and starts the Node, for up
to 14 days.

**Evidence.** **reported, reproduced**.

**Want.** Back-off up to a day; a withdrawn version is not tried again.

**Done when.** A test with a failing version counts the tries.

## 9. Cancel is refused as busy while hosts prepare

**Evidence.** **reported, reproduced**.

**Want.** Cancel works until the swap.

**Done when.** A test.

## 10. A coding node on the Gateway's own host blocks a protocol change

**Now.** The text asks for something that cannot be done there.

**Evidence.** **reported, read only**.

**Want.** The native updater on that host updates it with the Gateway, or the page gives
the exact command.

**Done when.** A test of the text and of the plan.

## 11. A deep state path cuts the updater off

**Now.** From 108 bytes the participant socket can be made but not reached.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** The Node refuses such a path for the socket and uses a short one it reports.

**Done when.** A test with a long path.

## 12. The state of a coding node on the same host is not in the snapshot

**Evidence.** **reported, read only**.

**Want.** It is, or the page says that it is not.

**Done when.** A test lists the snapshot.

## Comments

1. The coordinator keeps the hosts it backed up until each confirms the rollback,
   and the Gateway gives a held host no work. The page names each host and its state.
2. The Gateway answers `409 update_draining` to every change but Cancel from the
   backup to the end. The composer of a work, a pot conversation and a group keeps
   the refused text, says "Will be sent after the update" with a Cancel, and sends
   it once when the plan is over, a work's under the same command ID. Editing the
   draft or another account drops the send. It is held in memory only: after a
   restart of the app the draft is there and nothing sends it. The first message of
   a new work and editing a pot or a setting are not held.
3. A plan ended before the swap leaves the host as it was.
4. A participant finishes a swap, restart or rollback at its start and reports
   `restoring`.
5. A return by hand stays until the next approval.
6. A preparing host counts as present, a restarted coordinator waits for the hosts
   it knows, and catching up waits for running answers. A participant of
   `0.11.0-alpha.1` cannot be told which nodes are busy by an older coordinator.
7. The hosts are checked again before the Gateway reports itself drained.
8. Catching up backs off up to a day; a withdrawn version is not tried again.
9. Cancel works until the swap.
10. A node on the Gateway host that the updater restarts counts as covered; else the
    refusal gives the command.
11. Not done (optional): the updater does not depend on the crate that shortens
    long socket paths.
12. A node registered with `--state` in same-user mode is in the snapshot; otherwise
    the page names it.

Owner checks: D2 of the M11 list, and one update from `0.11.0-alpha.1` with a node
on a second host.
