# 34 Notifications stay registered and use the right times

Status: resolved

Blocked by: none

## 1. A failed removal of the old entry cancels the new Web subscription

**Evidence.** **reproduced**. Test:
[web-push-replace.patch](../repro/web-push-replace.patch), see the
[list](../repro/README.md).

**Want.** The new subscription stays; the old entry is removed later.

**Done when.** The linked test passes.

## 2. Clean-ups run into each other

**Now.** The automatic registration and "Try again" overlap, and the entry just
confirmed is removed. Old entries whose removal failed are forgotten.

**Evidence.** mixed: **reproduced**; **reported, read only**. Test:
[web-push-overlap.patch](../repro/web-push-overlap.patch), see the
[list](../repro/README.md).

**Want.** One registration at a time; removals are kept until done and never touch the
current entry.

**Done when.** The linked test passes, and one for a failed removal.

## 3. The settings page contradicts itself

**Now.** It says "The Gateway no longer has this browser" while the list loads, after a
failed read, or when another tab turned it on; "Not sure" stays after success. An old
tab of another account turns the new account's notifications off.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** The page follows the present state; a tab acts only for its own account.

**Done when.** A widget test for each.

## 4. A new push address that does not reach the Gateway is lost

**Now.** When the distributor changes the address while the Gateway is away, or loses
its registration, the app still says "on" and nothing arrives.

**Evidence.** **reported, read only**.

**Want.** The address is kept and sent later. The registration is checked at each start
and repeated when missing.

**Done when.** Kotlin tests for both.

## 5. Time zone, quiet hours and digest time of Web notifications

**Now.** The zone is sent once at registration. Turning notifications off and on resets
quiet hours.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** The zone is sent again when it changed. The settings survive.

**Done when.** Tests for both.

## 6. A notification can be late when the Gateway does not answer

**Now.** With the app not running, reading the state for more than 10 to 15 s lets
Android freeze the process before the notification is shown.

**Evidence.** **reported, assumed**. Assumed, not seen.

**Want.** After 5 s a general notification is shown and replaced when the state arrives.

**Done when.** A Kotlin test with a silent Gateway.

**Owner checks.** One push with the VPN off.

## 7. The macOS warning says "this phone"

**Want.** It says "this Mac".

**Done when.** A widget test.

## Comments

1. A confirmed subscription stays when the old entry cannot be removed. The removal is
   queued and tried again.
2. One registration or round of removals runs at a time. The queue is saved (on a shared
   computer in memory only) and never removes the entry in use. In the linked overlap
   test, Retry therefore sends after the first attempt has its answer, not beside it; the
   test expects that order.
3. "No longer has this browser" is said only against a list that was read; a change made
   in another tab is followed; "Not sure" goes once the subscription is confirmed; a tab
   signed in as an account that left touches nothing of the new one.
4. A new endpoint is saved until the Gateway has it, and the app registers with the
   distributor again each time it connects. An unchanged endpoint is not sent again: a
   phone removed from the list at the Gateway is not added back, and the page still asks
   to turn push off and on. The account is now part of what starts a new pairing stamp.
5. The zone is sent when it differs from the entry's. Levels, quiet hours and the summary
   time of an entry that goes are set on the one that replaces it.
6. After 5 s without the state of a question or a missed run, a notification that names
   nothing is shown, then replaced without sounding again, or removed. The delay assumed
   behind this (Android freezing the process) has not been seen on a device.
7. The test-push warning and the warning that pairing ends name this Mac.

Owner checks: one push with the VPN off; on a phone with a distributor, change or restart
the distributor while the Gateway is away, then open the app.
