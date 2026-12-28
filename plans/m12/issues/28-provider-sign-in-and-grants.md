# 28 Signing in to providers and management approvals always end

Status: resolved

Blocked by: none

## 1. The Claude Code and Antigravity switches cannot be saved on phones and Macs

**Now.** The app says "Could not save the change" (無法儲存變更). `isManagementPath`
(`packages/pirc_client/lib/src/transport/policy.dart`) lacks `/api/claude-code` and
`/api/antigravity`, so the grant is not sent and the Gateway answers 403. The Web app
works.

**Evidence.** Read in the client and the Gateway on `327fdb9fb`; reported by the owner
on `0.11.0-alpha.1`.

**Want.** Both paths carry the grant. A failed save says why (no grant, expired, notice
changed, disk) with the request ID.

**Done when.** `m6_client_test.dart` lists both paths, and a test compares the client's
list with the paths the Gateway refuses to devices, so a new one cannot be forgotten.

**Owner checks.** Turn both switches on from the phone.

## 2. Cancelling a sign-in leaves it open for ten minutes

**Now.** Cancel, a tap outside, or closing before the Gateway answers does not end the
sign-in. The next attempt gets 409 "already in progress" for up to 10 minutes.

**Evidence.** **reported, reproduced**.

**Want.** Closing ends it, also when the answer comes late. A new sign-in by the same
user replaces the user's own open one.

**Done when.** Widget tests for the three ways; a Gateway test for the replacement.

## 3. The sign-in dialog does not notice the end

**Now.** After a Gateway restart or an expired grant it asks every second and still
shows the dead address. A late older answer turns a finished sign-in back to waiting. An
old error stays beside a valid sign-in.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** It ends with the reason and "Start again". Older answers are ignored.

**Done when.** A widget test for each.

## 4. A failed claim stays at "Waiting for approval"

**Evidence.** **reproduced**. Test:
[management-claim.patch](../repro/management-claim.patch), see the
[list](../repro/README.md).

**Want.** The app tries again while the approval is valid, and otherwise says so.

**Done when.** The linked tests pass.

## 5. Approvals that ended still look alive, or the reverse

**Now.** Refused requests (the sixth in five minutes, offline) and an expired grant show
no reason. After a Gateway restart the app believes in its grant for up to 15 minutes
and shows only failed lists. The browser page keeps Approve and Deny after the request
was decided elsewhere. Polling goes on after sign-out.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** Each state has its sentence and the next step; a 403 ends the app's belief in
the grant.

**Done when.** A widget test for each.

## 6. The sign-in dialog has no tests

**Evidence.** **reported, read only**.

**Want.** Tests for start, poll, answer, finish and cancel come with this ticket.

**Done when.** They exist and fail when each of the defects above is put back.

## Comments

1. The app sends the grant to change `/api/claude-code` and `/api/antigravity`, and only
   then. The Gateway's list of refused routes is compared with
   `packages/pirc_client/test/device_refused_routes.json` by a Gateway test, and the
   client's rule with the same file by `m6_client_test.dart`. A failed save says why, with
   the request ID. What the Gateway accepts is unchanged.
2. The three ways of closing already ended the sign-in; widget tests now hold that. A
   cancel that never reached the Gateway, or a lost answer to the start, left it open:
   a new sign-in by the same user now replaces it. Another user's is refused as before.
3. The dialog ends with the reason and "Start again" (or "Ask for access"), drops older
   answers and clears a complaint whose question is gone.
4. A failed claim is tried again while the request is valid. A lost answer to the claim
   says so, and the grant nobody holds is ended.
5. Each way an approval ends has its sentence. A 403 to a request that carried the grant
   ends the app's belief in it. The browser page reads a waiting request again.
6. `sign_in_dialog_test.dart`; it fails with the old dialog and without the cancel.

Owner checks: turn both switches on from the phone.
