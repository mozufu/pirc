# 23 A checkpoint can be previewed and recovered in the app

Status: resolved

Blocked by: 22

Decision: P89. When the checkpoint store is full or a file cannot be read, the agent's
write still happens and the entry is marked "cannot be undone". The panel can do the
whole recovery, still shows a prepared copy after leaving it, and can release it.
Checkpoints stay off by default (`PIRC_CHECKPOINT_WORKSPACES`).

## 1. "Continue" in the panel is always refused

**Now.** The app always sends the same review flags, so the Node answers that unresolved
paths need a review.

**Evidence.** **reported, read only**. Test:
[recovery-panel-continue.patch](../repro/recovery-panel-continue.patch), see the
[list](../repro/README.md).

**Want.** The panel shows the paths and sends the user's choices.

**Done when.** The linked tests pass (Linux with `bwrap`).

## 2. A conversation with a prepared copy can be neither used nor deleted

**Now.** Delete marks the conversation and then stops, for good.

**Evidence.** **reported, read only**. Test:
[delete-with-recovery-copy.patch](../repro/delete-with-recovery-copy.patch), see the
[list](../repro/README.md).

**Want.** Deleting works. A prepared copy is released, an opened one stays as its own
conversation (P86).

**Done when.** The linked tests pass (Linux with `bwrap`).

## 3. Folders with capital letters cannot be previewed

**Evidence.** **reported, read only**. Test:
[mixed-case-checkpoint.patch](../repro/mixed-case-checkpoint.patch), see the
[list](../repro/README.md). Needs a case-sensitive file system; it does not show on a
default Mac.

**Want.** Names are folded only for comparing.

**Done when.** The linked test passes on Linux CI.

## 4. Unrelated files block writes and recovery

**Now.** A full store refuses the agent's writes. An ignored log that grows, `git add`,
more than 20,000 ignored files, one unreadable folder or one failed listing makes every
preview or copy invalid.

**Evidence.** **reported, read only**.

**Want.** Writes go on, marked. Ignored files do not count. What cannot be read is
listed and left out.

**Done when.** A test for each.

## 5. Prepared copies expire, vanish, double or cannot be released

**Now.** A copy made while the agent is open expires when it ends. Leaving the panel
hides it. A repeated request after a lost answer makes a second one. Only four can exist
and nothing removes one. A copy can hold empty files the user never had, and continuing
right after recovery is refused once.

**Evidence.** mixed: **reported, reproduced**; **reported, seen once**; **reported, read
only**.

**Want.** A copy is tied to the user's files only, is listed until released, is made
once for each request ID, and has "Release". Extra files are left out, and the lock is
waited for briefly.

**Done when.** A test for each; widget tests for the list and Release.

## 6. Preview is refused after a shell command or two edits of a file, without saying why

**Now.** The user has to guess which row to clear.

**Evidence.** **reported, read only**.

**Want.** The rows that cannot be undone start cleared, with the reason beside them.

**Done when.** A widget test with a shell step and a file changed twice.

## 7. A workspace inside a repository records ignored files

**Now.** The ignore rules of the repository above are not used, so ignored files are
recorded and copied and not listed as left out.

**Evidence.** **reported, read only**.

**Want.** The rules of the repository the folder belongs to are used, as in the Git
panel.

**Done when.** A test with a subfolder.

## 8. Writes in a submodule are refused while checkpoints are on

**Evidence.** **reported, read only**.

**Want.** The write happens; the entry is marked "cannot be undone".

**Done when.** A test.

## 9. File access lists are not part of a copy

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** The copy keeps them, or the panel says they were not kept.

**Done when.** A test on Linux.

## Comments

- 1: the panel sends the picked changes as reviewed, lists what each path became
  and asks to keep the rest before continuing. The patch's API journeys with the
  former flags were dropped: they describe what the panel no longer sends. The
  panel journey (`the_shipped_panel_recovers_a_change`) runs when `RECOVERY_APP`
  is set and passed on macOS.
- 2: deleting releases copies no conversation is in; an opened one stays. A copy
  claimed by a continuation which then crashed before the new conversation was
  saved is kept and not listed after its source is deleted.
- 3: fixed; checked on a case-sensitive volume.
- 4: writes go on; a copy follows only the content of the files it holds.
- 5: placeholders of a running sandbox are left out, the writer lock is waited
  for, a repeat of one previewed request has the same key, and copies have
  Release (`checkpointRelease`). Opened copies no longer count towards the
  reservation limit.
- 6: fixed in the panel.
- 7: the ignore rules of the repository above are used. A folder that repository
  ignores as a whole is treated as having none, so it can still be recovered.
- 8: the write happens and the entry cannot be undone.
- 9: not kept; the panel says so at the preview and on each copy.
- The panel names what is recorded in the app's language; golden images cover
  the run, the preview and a prepared copy.
- Owner checks: recover in the panel on a Linux node, and read the panel on a
  phone.
