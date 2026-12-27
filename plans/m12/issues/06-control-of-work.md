# 06 Sending takes control, on every device and tab

Status: ready-for-agent

Blocked by: 05

Decision: P83. Sending takes control by itself, as `roadmap.md` M4 step 13 already says.
When it cannot, the app names the device that has it.

## 1. A second tab of the same browser makes the first one unable to send

**Now.** Both tabs use the same `clientId`, and opening a conversation takes a new lease
(`session_controller.dart`). After that the first tab's sends fail silently. The
quick-reply window of the same phone does the same.

**Evidence.** **reproduced**. Test:
[second-tab-control.patch](../repro/second-tab-control.patch), see the
[list](../repro/README.md).

**Want.** The first tab takes control again when it sends.

**Done when.** The linked tests pass for a second tab, the quick-reply window, the
terminal and a lost reply.

## 2. Send does nothing and says nothing

**Now.** This happens without control when the control route cannot be reached; for
about 10 s after 30 s in the background; for about 10 s after a Node restart; and for
about 30 s after a reconnect while another device holds control but the app shows
nobody.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** Send either takes control and sends, or says within a second what it waits
for. The text stays in the composer.

**Done when.** A widget test for each of the four; none ends without a visible change.

## 3. A late answer turns the control display back

**Now.** When control answers reach the Gateway out of order, its copy goes back to the
old holder, and the new holder's next send is refused once. `control_changed` is also
published outside the lock.

**Evidence.** mixed: **reported, reproduced**; **reported, read only**.

**Want.** The copy accepts only a newer generation, and events carry it in order.

**Done when.** A test delivers two answers reversed and the later one stays.

## 4. A hidden browser tab loses control every minute

**Now.** Browsers slow the timers of hidden tabs to one a minute, so a 30 s lease
expires each minute. After a dropped socket the app can also believe it still has
control.

**Evidence.** mixed: **reported, seen once**; **reported, read only**.

**Want.** Coming back to the tab checks control before the first send, which then works.
The lease length stays.

**Done when.** A test with a slowed timer and with a dropped socket: the first send
after returning succeeds.

## 5. A confirmation answered elsewhere disappears without a word

**Now.** When another device answered a schedule, calendar or memory confirmation, the
card vanishes here, and an approval pressed here is refused without a reason.

**Evidence.** **reported, reproduced**.

**Want.** The card says it was answered on another device and how.

**Done when.** A widget test for both orders. An additive field for the answer needs one
schema step on the Gateway.

## 6. Smaller control defects

**Now.** The notification's answer sheet keeps its button off after one failed
take-over. The "used just now" rule and lease expiry compare clocks of different hosts,
so a Node clock 30 s behind blocks every send. On reconnect the clean-up of the old link
can remove control just taken on the new one.

**Evidence.** **reported, read only**.

**Priority.** Optional: see the spec.

**Want.** The button works again; expiry is a duration, never another host's wall clock;
clean-up touches only its own link.

**Done when.** One test for each.
