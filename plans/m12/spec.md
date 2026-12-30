# M12 Bug fixes and stability

[Open work](../README.md) · [Roadmap](../roadmap.md) · next: [M13](../m13/spec.md)

Goal: what pirc 0.11.0 already has works as it says, also when a network breaks, a
program stops or two devices are in use. No new features, except where a missing state is
the defect. Decisions: P81 to P91 and P104 in [Open work](../README.md).

**Done when** every ticket is `resolved`, or the owner has accepted what is left, and the
owner has finished the checks on their devices.

## Order

Losing data comes before running twice or getting stuck, then wrong display, then cost.
The areas are independent of each other where "Blocked by" does not say otherwise.

**Work: conversations, stopping, hosts**

- [01 Stop ends the work, and nothing starts again by itself](issues/01-stop-means-stop.md)
- [02 Queued messages are never lost](issues/02-queued-messages.md)
- [03 Hooks cannot block Stop or outlive their time limit](issues/03-hooks-and-stop.md)
- [04 What a run says after its Node stopped or its agent died](issues/04-node-stop-outcomes.md)
- [05 The first message of a conversation arrives once, or says why not](issues/05-first-message.md)
- [06 Sending takes control, on every device and tab](issues/06-control-of-work.md)
- [07 A conversation shows what the Gateway has](issues/07-conversation-stays-current.md)
- [08 Check results belong to the run they are shown on](issues/08-project-checks.md)
- [09 Switching a conversation's host or folder always ends somewhere](issues/09-environment-switching.md)
- [10 Long conversations stay cheap to read and extend](issues/10-cost-of-long-conversations.md)

**Pots**

- [11 Messages to a pot are delivered once and never dropped](issues/11-pot-delivery.md)
- [12 A pot's question reaches the user and always ends](issues/12-pot-questions.md)
- [13 Budgets hold money back correctly and say which limit was reached](issues/13-budgets.md)
- [14 The loop guard stops loops, not the user's own requests](issues/14-loop-guard.md)
- [15 Pausing, archiving, handing over and deleting leave nothing behind](issues/15-pot-lifecycle.md)
- [16 The chat shows every message in order, in full and at once](issues/16-pot-messages-shown.md)
- [17 Pot and group forms save what the user saw](issues/17-pot-forms.md)
- [18 Lists do not get slower as history grows](issues/18-pot-lists-cost.md)

**Calendar and schedules**

- [19 Editing an event changes only what the user changed](issues/19-calendar-editing.md)
- [20 Times stay right across clock changes](issues/20-time-zones.md)
- [21 Scheduled runs always end and can be found again](issues/21-schedule-runs.md)

**Files, checkpoints, panels**

- [22 The agent's file tools change exactly what they say](issues/22-agent-file-tools.md)
- [23 A checkpoint can be previewed and recovered in the app](issues/23-checkpoints.md)
- [24 Terminal and browser panels say when they are cut off, and return](issues/24-terminal-and-browser-panels.md)
- [25 Files, Git and Tasks panels show the present state](issues/25-files-and-git-panels.md)

**Models, usage, memory**

- [26 Provider errors are recognised and conversations stay usable](issues/26-provider-streams.md)
- [27 Usage and prices are recorded correctly](issues/27-usage-and-prices.md)
- [28 Signing in to providers and management approvals always end](issues/28-provider-sign-in-and-grants.md)
- [29 Repository memory learns, shows and forgets correctly](issues/29-repository-memory.md)
- [30 Automatic compaction succeeds and does not repeat](issues/30-compaction.md)
- [31 Memory work does not grow with the size of the ledger](issues/31-memory-cost.md)

**Connection, Web, interface**

- [32 The app comes back quickly and tells the truth about the connection](issues/32-reconnecting.md)
- [33 Pairing survives a proxy error and a lost answer](issues/33-pairing.md)
- [34 Notifications stay registered and use the right times](issues/34-notification-registration.md)
- [35 The Web app starts offline, updates, and draws text without jumps](issues/35-web-offline-and-fonts.md)
- [36 Drawing and typing cost no more than they must](issues/36-client-cost.md)
- [37 Messages are drawn completely and correctly](issues/37-rendering.md)
- [38 Input methods work in every text field](issues/38-input-methods.md)
- [39 Everything can be used with a screen reader and large text](issues/39-accessibility.md)
- [40 The Chinese interface has no English sentences](issues/40-chinese-interface.md)

**Updates**

- [41 An update across hosts ends in one known state](issues/41-updates-across-hosts.md)
- [42 The updater reads its journal, checks space and says what it did](issues/42-updater-journal-and-checks.md)

**Foundations**

- [43 Reliability items of the M9 review](issues/43-reliability-items.md)
- [44 Tests protect the rules that matter](issues/44-test-coverage.md)
- [45 Releases carry the notices of everything inside](issues/45-release-notices.md)
- [46 The documents describe what is there](issues/46-documentation.md)
- [47 Code without a user is removed](issues/47-unused-code.md)

A pre-release is made only when the owner asks for one. The tickets that would help its
testers most are 01 to 07, 11, 12 and 38, and of M13 "The pot's state is visible from the
first moment", "Message bubbles, menu and copying" and "Pots find and reach each other".

## Evidence labels

Each problem says how it is known. The words mean:

| Label                          | Meaning                                                                                               |
| ------------------------------ | ----------------------------------------------------------------------------------------------------- |
| **reproduced**                 | A test showed it on `327fdb9fb` (2026-12-27); the ticket links the test                               |
| **read**                       | Found by reading the code of `327fdb9fb`; no run                                                      |
| **reported, reproduced twice** | A review of `b2ec2653` (2026-12-23) reproduced it, and a second reviewer did too. Not run again since |
| **reported, reproduced**       | The same review reproduced it once                                                                    |
| **reported, seen once**        | It was seen in one run or on one device and not isolated                                              |
| **reported, read only**        | That review found it by reading                                                                       |
| **reported, assumed**          | A conclusion without a direct proof. Check it first                                                   |
| **reported, not reproduced**   | Tried without success. Check it first; closing it is a good result                                    |
| mixed                          | The parts of the problem are known in different ways, listed in order                                 |

`b2ec2653` is an ancestor of `327fdb9fb`. A "reported" problem may have been repaired in
between.

Tests that show a defect are in [repro/](repro/README.md).

A problem marked **Optional** is done when its ticket is being worked on anyway and it is
cheap there. Otherwise add a line under `## Comments`, and it is open for 0.11.1.

## How to work

[AGENTS.md](../../AGENTS.md) and [issue-tracker.md](../../docs/agents/issue-tracker.md)
apply. In addition:

- Take tickets in the order of their numbers when nothing blocks them. One branch for each
  ticket, one commit for each numbered problem in it with its test.
- Reproduce first. When a problem does not appear any more, or never did, write under
  `## Comments` what was tried and leave the code alone.
- Look at the surroundings of a change with [P72](../README.md) in mind: opened menus,
  dialogs and pickers match pirc in both themes and both languages, on phones and wide.
- Names of files and functions are from `327fdb9fb`. Search again when they moved.
- "Owner checks" are done by the owner on a real device, account or second host. They do
  not hold a ticket back; list them in the report.
- Something that could be a security weakness is reported to the owner and written nowhere
  in the repository.

## Defaults chosen in this plan

The owner decided the behaviour; these numbers and details were filled in while writing.
They are used unless the owner says otherwise:

- An agent without work ends after 30 minutes.
- Compaction runs again only after a fifth of the window is free, and after a failure when
  the conversation has grown by 5%.
- The app reconnects after 45 seconds without a frame and shows no banner under 3 seconds.
- A pot with only a money limit gets a limit of 5,000,000 tokens a day for models without
  a price (owner, 2026-12-30).
- A folder outside the home folder that was a project before can be added again.
- Bringing back memory offers "Start from the Node's copy" and "Start from the Gateway's
  copy".
- A provider entry can say that its server sends no end event.
- Claiming one pairing twice within a minute gives the same token.
- A second Node with the identity of one that is connected is refused.
- The Android release build runs in CI once a week.

Tickets name the additive database steps they need (new columns or tables that an older
version ignores). Agreeing to this plan approves those. Any other change of a schema, of
`API_VERSION`, `NODE_PROTOCOL_VERSION` or a size budget needs a question first.

## Not in this effort

New features (M13), the plan of [0.11.1](../v0.11.1/spec.md), and import (P32).
