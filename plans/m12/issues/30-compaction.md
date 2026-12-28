# 30 Automatic compaction succeeds and does not repeat

Status: resolved

Blocked by: 26

P105 holds the present rule: automatic at 80% or 400,000 tokens, whichever is first, or
the user's 25 to 95%.

## 1. Compaction fails when the user's text looks like a label

**Now.** Text such as `[user]` or `[custom]` in the user's limits, or a limit the user
changed later, makes the check of the summary fail again and again.

**Evidence.** **reported, seen once**.

**Want.** Labels are escaped, and a changed limit counts in its latest form.

**Done when.** Tests with both.

## 2. A long Chinese conversation cannot be compacted for a smaller model

**Evidence.** **reported, seen once**.

**Want.** The pages are measured in tokens with a margin, and halved when refused.

**Done when.** A test from a window of 1M to 128k.

## 3. Compaction with each message at about 100k

**Evidence.** **reported, seen once**. The rule changed since; confirm it.

**Want.** After a compaction the conversation is at least 20% of the window below the
limit, or automatic compaction waits until it has grown by that much.

**Done when.** A test with a fixed size prompt counts compactions over 20 messages.

## 4. Structured answers that are nearly right count as failed

**Now.** An answer with extra text around the JSON fails and backs off for everything
under the same key. Work the user wrote in never compacts later instructions of a pot.

**Evidence.** **reported, read only**.

**Want.** Fences and surrounding text are accepted; the back-off belongs to one
conversation. A pot's instructions can be compacted.

**Done when.** Table tests.

## 5. Each page of a compaction reads the whole conversation

**Evidence.** **reported, read only**.

**Want.** A page reads its own part.

**Done when.** A test counts messages copied.

## 6. A failed compaction is tried again each turn

**Now.** When it fails below the hard limit it may be repeated, and paid for, with every
message.

**Evidence.** Read, not reproduced.

**Want.** It waits until the conversation has grown by 5% of the window.

**Done when.** A test with a failing model.

## Comments

All six were handled, with a fake model; no real provider was called.

1. Escaping a block header twice now changes nothing, a quoted limit is compared
   in the same form as the summary records it, and an accepted change needs no
   proof on later pages.
2. Pages are measured in estimated tokens and requests are filled to three
   quarters of the model's room. A request refused as too long is halved, up to
   four times.
3. Automatic compaction now waits until the conversation has grown by a fifth of
   the window since the last one.
4. The handoff and the repository extraction answers are read out of fences and
   surrounding words. The retry limit of a compaction is recorded in its own
   conversation, so nothing changed there. A pot's instructions already could be
   compacted: a later change made them begin a task. A test now covers it.
5. A change since the report already stopped a page from copying the history.
   What remained was that filling a request wrote its earlier pages out again
   for each page; each page is now measured once.
6. A failed compaction below the hard limit waits for a twentieth of the window.
