# 17 Pot and group forms save what the user saw

Status: resolved

Blocked by: none

## 1. An old form overwrites a newer group

**Now.** While the group's edit sheet is open, another device saves. A resize or the
keyboard makes the sheet take the new revision, so saving sends the old name and members
without a conflict.

**Evidence.** **reported, reproduced**.

**Want.** The sheet keeps the revision it opened with. A conflict keeps the user's text
and shows what changed.

**Done when.** A widget test resizes the sheet between the two saves.

## 2. A lost answer makes a second pot or group

**Now.** The form shows raw English and Create stays active; pressing it makes a second
one with the same name.

**Evidence.** **reported, seen once**.

**Want.** The app sends one creation ID for the form; the Gateway returns the one
already made. This is an additive field with a capability.

**Done when.** A test loses the answer and presses again: one pot.

## 3. "Not sure it was deleted" never goes away for a group

**Evidence.** **reported, read only**.

**Want.** A 404 on the status check means it is deleted.

**Done when.** A widget test.

## 4. Watching a project with separate folders reports nothing

**Now.** In a workspace with one folder per conversation (the Research and Scratch
recipes) a pot that observes the project never gets a result, without any word.

**Evidence.** **reported, reproduced**.

**Want.** Observing a project covers every present and later conversation of it, in its
own folder too (P85).

**Done when.** A conformance test with such a workspace delivers a result.

## 5. A review interval of hours is shown as "every day"

**Evidence.** **reported, reproduced**.

**Want.** The real interval is shown.

**Done when.** A widget test for one hour.

## 6. A memory change is approved without seeing the entry

**Now.** Approving "remove" or "replace" in Settings → Memory shows neither the entry
concerned nor the source text, and sends no version.

**Evidence.** **reported, reproduced**.

**Want.** The card shows the old and the new text and the source. A changed entry is
refused and shown again.

**Done when.** A widget test and a Gateway test for the version.

## 7. Replacing the chat node points to a page that does not exist

**Now.** The refusal and two documents send the user to "Settings → Assistant".

**Evidence.** **reported, reproduced**.

**Want.** Settings → Devices and hosts shows the chat node with "Release", which uses
the existing route; the texts name that page.

**Done when.** A widget test, and a test that a new chat node registers afterwards.

## 8. A group name with composed emoji is counted differently

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** App and Gateway count the same way.

**Done when.** A test with a flag and a family emoji at the limit.

## 9. Dispatch and observation around their edges

**Now.** An ended work counts against `maxConcurrentWorks` for two minutes. A lead pot
that was paused still gets the event, and the user is not told. The same event can be
handed out twice without an `eventId`. A run that ended during a disconnect never
reports its end to observers.

**Evidence.** **reported, read only**.

**Want.** Each is corrected.

**Done when.** A test for each.

## Comments

1. The edit sheet keeps the revision it opened with; a conflict keeps the text and
   shows what changed.
2. The form sends one creation ID (capability `potCreationId`). The ID of the new pot
   or group is derived from the owner, the kind and the creation ID, so there is no
   new table. A repeated request gets the one already made; edits made to the form
   after the lost answer are not applied to it. If it was deleted in between and
   something still refers to the old ID, a new one with a random ID is made; a second
   lost answer of that request would make another.
3. A 404 on the status check reads as deleted.
4. Observing a workspace or a project covers its conversations in folders of their
   own.
5. The profile and the form show the real review interval.
6. The proposal card shows the entry concerned, the new text and the source, and
   sends the version it showed; a changed entry is refused and read again.
7. Settings → Devices is now "Devices and hosts" and shows the chat node. "Release"
   is offered in a browser only, as the Gateway route is for the browser; elsewhere
   the card says so.
8. The app counts a group name in code points, as the Gateway does.
9. An ended work no longer counts against the limit. A lead pot that is not active
   holds no other pot back from telling the user. A start that names no event claims
   the event its causal root began with. A run that ended while its node was
   disconnected is reported to the observers at the node's first report afterwards;
   a Gateway restart in between forgets it.

Owner checks: the renamed settings page and the chat node card on a phone and in a
browser.
