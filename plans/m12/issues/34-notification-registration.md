# 34 Notifications stay registered and use the right times

Status: ready-for-agent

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
