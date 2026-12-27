# 29 Repository memory learns, shows and forgets correctly

Status: ready-for-agent

Blocked by: none

Decisions: P86 (notes outlive the conversation that taught them and can be removed one
by one).

## 1. A conversation that never ran stops the memory of the whole repository

**Evidence.** **reproduced**. Test:
[memory-unstarted-conversation.patch](../repro/memory-unstarted-conversation.patch), see
the [list](../repro/README.md).

**Want.** It is skipped.

**Done when.** The linked test passes.

## 2. Beyond 50 notes only the oldest reach the model

**Now.** `workspace.context` fills up from the oldest and stops at 50 notes or 12,000
bytes. New notes never reach a conversation, corrections cannot replace old ones, and
one long first note leaves nothing. No sign that notes are missing.

**Evidence.** **reported, reproduced twice**.

**Want.** The newest and the most relevant to the present folder and message come first,
one long note is shortened, and the answer says how many were left out. The memory page
shows the same.

**Done when.** Tests with 80 notes, and with one oversized note.

## 3. One bad exchange stops learning for the repository

**Now.** The extraction model never returns valid JSON for one exchange; or an already
processed message was edited; or an exchange is larger than 128 KiB; or one commit met a
lock. Learning stops, in the first case while paying again after each run.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** After three failures the exchange is skipped and noted. An edited message is
taken from its present branch. The memory page shows the state and the reason.

**Done when.** A test for each; the others learn on.

## 4. Memory is off for good after the Node was restored from a backup

**Now.** The refusal protects withdrawn notes, but no command or setting leads out of
it.

**Evidence.** **reported, seen once**.

**Want.** The memory page explains it and offers "Start from the Node's copy" or "Start
from the Gateway's copy", with what each loses.

**Done when.** Tests for both; withdrawn notes do not return unasked.

## 5. Notes of a deleted conversation block clearing and are not all visible

**Now.** `/om:workspace clear` is refused with "contains another owner's memory" for
ever. The notes are hidden on the Node but still found on the Gateway. A replaced note
cannot be forgotten alone.

**Evidence.** mixed: **reported, seen once**; **reported, read only**.

**Want.** Such notes stay with the project, are listed on both sides, and can be removed
one by one or all together.

**Done when.** Tests for each.

## 6. Notes are missing from a request while another conversation writes

**Evidence.** **reported, seen once**.

**Want.** The read is repeated, or the last known notes are used.

**Done when.** A test with a writer in the window.

## 7. A pot's change overwrites the user's newer one

**Evidence.** **reported, read only**.

**Want.** A change without `baseRevision` is refused with the present text.

**Done when.** A test.

## 8. Searching and recalling

**Now.** A pot's `history_search` and `history_read` do not find what the user said to
it. Recalling a note of an enabled repository never reaches its source conversation,
although the Node is online. Full-width and non-ASCII capital letters are not matched.
Summaries can cut an emoji, and Chinese queries over 333 characters are refused.

**Evidence.** **reported, read only**.

**Want.** All are found; limits count characters.

**Done when.** A test for each.

## 9. A replaced journal file can become unreadable

**Now.** A program that ignores the lock replaces the file in the moment of a commit,
and the new entry goes to an unchecked file.

**Evidence.** **reported, read only**.

**Want.** The file's identity is checked before writing.

**Done when.** A test replaces it in the window.
