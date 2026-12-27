# 09 Switching a conversation's host or folder always ends somewhere

Status: ready-for-agent

Blocked by: none

Switching is off by default (`PIRC_ENVIRONMENT_SWITCHING`). These defects are fixed
before it can be offered more widely; the default does not change here.

## 1. After confirm and an immediate cancel the conversation gets no answers

**Now.** If the agent is still alive when a confirmed switch is cancelled, no later
message reaches a model.

**Evidence.** **reported, read only**.

**Want.** A cancelled switch leaves the conversation as it was.

**Done when.** A test confirms, cancels and gets an answer to the next message.

## 2. A switch can block the conversation for good

**Now.** If the Node had crashed while the conversation used a browser or an approved
host command, a confirmed switch cannot be installed, confirmed or cancelled, although
the preview allowed it. Turning the feature off during a switch hides the banner and its
Cancel, and the lock stays.

**Evidence.** **reported, read only**.

**Want.** The preview tells it beforehand. The owner can end it: after proof that the
old process is gone, or by confirming each open item. A switch under way can be ended
while the feature is off.

**Done when.** A conformance test for the crash case and one for the feature turned off.

## 3. A cancel that is lost, impossible or invisible when the host is away

**Now.** A cancel whose request to the Node was lost is never finished. While the source
host is offline the user cannot cancel and is not told why. After more than 10 s offline
"Cancel" and "Continue anyway" do not come back. After Cancel the banner does not
change.

**Evidence.** **reported, read only**.

**Want.** Cancel is recorded on the Gateway at once, also offline, shown as "Cancelling,
waiting for <host>", and finished when the host returns.

**Done when.** Tests with the host away before, during and after Cancel. A change of the
Node protocol goes to the owner first.

## 4. The target project can be removed while the switch waits

**Now.** The switch still installs into the removed project; the conversation leaves the
list and opens with 404.

**Evidence.** **reported, seen once**.

**Want.** Removing a project that is the target of a waiting switch is refused with the
reason.

**Done when.** A test for the refusal.

## 5. The banner does not say what is happening

**Now.** A refused confirm shows nothing. The end does not say that old access could not
be proven removed or that nothing has started. "Continue anyway" does not list what it
covers and is offered when it is always refused. A second switch from another device
shows as already done. Three internal codes appear as text.

**Evidence.** mixed: **reported, seen once**; **reported, read only**.

**Want.** Each state has one sentence in both languages and only the actions that work.

**Done when.** A widget test and a golden for each state.

## 6. Old folder in use after the switch

**Now.** The Files and Git panels keep listing the old folder; after two switches
without a message the model is told the first folder; a first message accepted but not
yet sent is stuck after a switch.

**Evidence.** **reported, read only**.

**Want.** Panels reload, the model gets the current folder, and the first message goes
to the new one.

**Done when.** A test for each.

## 7. A waiting switch makes the app and the Gateway trigger each other

**Now.** In "waiting for review" each step is announced and each announcement causes a
step: about 50 requests a second, also in the background.

**Evidence.** **reported, seen once**.

**Want.** Reading the state never advances it.

**Done when.** A test opens the page for a fake minute and counts at most a few
requests.

## 8. A read-only grant on a parent folder makes the workspace read-only

**Now.** On Linux a read-only grant that contains the workspace hides its write access,
while the page shows the workspace as writable.

**Evidence.** **reported, read only**.

**Want.** The workspace keeps its write access under a read-only grant of a parent
folder, and the page shows the effective access.

**Done when.** A sandbox test on Linux CI with a read-only grant of the parent.
