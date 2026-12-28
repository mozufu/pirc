# 15 Pausing, archiving, handing over and deleting leave nothing behind

Status: needs-info

Blocked by: 11

Decisions: P85, P86. Events during a pause are put together into one summary when the
pot resumes. A consent does not move to the pot that takes work over; it asks again. A
pot can be deleted while its host is away; what is on the host is removed when it
returns.

## 1. Events during a pause are dropped although the text promises them

**Now.** The pause sheet says events wait and are delivered on resume. They are dropped.

**Evidence.** **reported, seen once**.

**Want.** On resume the pot gets one summary of what it missed: ended work, failed
schedules, calendar events. Not one wake for each.

**Done when.** A test with five events during a pause sees one wake with five entries.

## 2. "Hand everything to ..." leaves items with the archived pot

**Now.** What the receiver cannot take is neither handed over nor ended: work, reminders
that ring after a restore, the host role of a group, claimed events. An archived host
means unaddressed group messages wake nobody, and an archived member is still counted as
woken.

**Evidence.** mixed: **reported, seen once**; **reported, read only**.

**Want.** Before confirming, the sheet lists what cannot be handed over, and the user
ends it or picks another receiver. A group gets a new host first. Archived pots are not
woken.

**Done when.** Tests for each kind of item, and for a group whose host is archived.

## 3. A reminder added while the archive or delete sheet is open is cancelled unseen

**Evidence.** **reported, reproduced**.

**Want.** Confirming with a changed list shows the new list first.

**Done when.** A test adds a reminder while the sheet is open.

## 4. Handovers whose receiver was deleted

**Now.** Confirming a card whose receiver is gone gives the work to the user. Old labels
disagree about who got it. After the first pot is deleted a third pot can open the same
event's work again.

**Evidence.** mixed: **reported, seen once**; **reported, read only**.

**Want.** Such a card is refused with the reason. The record keeps the receiver's name.
The event stays claimed.

**Done when.** A test for each; the label and the list agree.

## 5. Consents after a handover

**Now.** P8 says consents move to the successor; the program does not do that, and the
texts differ.

**Evidence.** **reported, read only**.

**Want.** The program's behaviour is the rule (P86): the receiver asks again.
`plans/pots.md` and the guide say so.

**Done when.** The handover sheet names the open consents that end.

## 6. Deleting a pot while its host is away keeps its transcript there

**Now.** The app reports the pot as deleted, but the full conversation file stays on the
Node for good.

**Evidence.** **reproduced**. Test:
[delete-pot-host-away.patch](../repro/delete-pot-host-away.patch), see the
[list](../repro/README.md).

**Want.** The removal is kept and done when the Node returns. The pot's row says
"Waiting for the host to clean up" until then.

**Done when.** The linked test passes; a widget test for the row.

## 7. References to deleted things

**Now.** An observed conversation that was deleted blocks every later change of the
pot's settings. A deleted work still counts as running in previews and handovers. Unread
notices of a deleted pot become rows without a name.

**Evidence.** **reported, read only**.

**Want.** A missing source is shown as deleted and does not block saving; deleted work
does not count; the notice keeps the name.

**Done when.** A test for each.

## 8. A message to a deleted pot is stored and nobody answers

**Evidence.** **reported, read only**.

**Want.** The send is refused with the reason.

**Done when.** A test sends to a deleted pot's thread.

## Comments

1. Done. Events a pot misses while paused, or while the chat host is away, reach it as
   one summary; one it may no longer observe is left out.
2. Done. What a receiver cannot take is listed and refuses the retirement until it has
   another receiver or ends. A group gets a new host first, the claim on an observed
   event moves with its work, and archived pots are not woken.
3. Done. A retirement must name every follow-up, work and hosted group the pot holds,
   so a changed list is read and shown again before anything goes.
4. Done. The card is refused with the receiver's name, and the record and the message's
   label keep it (column `pot_handovers.to_name`).
5. Done. The handover and the retire screen name the consents that end; `plans/pots.md`
   and the guide say the receiver asks again.
6. Done. The removal is recorded with the deletion (table `pot_session_cleanups`, IDs
   only), survives a restart and is retried when the host connects. The pot's row says it
   waits for the host. A host taken out of `PIRC_NODE_TOKENS` ends the wait without the
   removal being recorded as done.
7. Partly done. A deleted conversation or folder is shown as deleted and no longer blocks
   saving, and deleted work does not count. **Not done: a notice of a deleted pot still
   loses its name.** The name and note go with the pot's rows, so keeping them needs a
   further additive column (`obs_notifications.kept_notes_json`), which awaits the
   owner's approval.
8. Done. A message to a deleted pot is refused and not stored.

Owner checks, on real devices: delete a pot while its host is off, then start the host
and confirm the files are gone and the row disappears.
