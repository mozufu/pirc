# M13 Experience and new features

[Open work](../README.md) · [Roadmap](../roadmap.md) · before: [M12](../m12/spec.md) ·
later: [0.11.1](../v0.11.1/spec.md)

Goal: 0.11.0 is pleasant to use from the first minute, and the things its owner missed in
`v0.11.0-alpha.1` are there. Decisions: P90 to P102 and P106 to P108 in [Open work](../README.md).

**Done when** every ticket is `resolved` and the owner has tried the result on Android, Web
and macOS.

## Order

It follows M12. Tickets whose blockers are resolved may start earlier. Ticket 32 comes first
(the owner, 2026-12-31).

**The browser**

- [32 A page opens while one of its frames still loads](issues/32-frames-still-loading.md)

**The app: messages, gestures, looks**

- [01 Chat shows Markdown, and long messages open clearly](issues/01-chat-markdown.md)
- [02 Message bubbles, menu and copying](issues/02-bubbles-and-message-menu.md)
- [03 The composer: size, Stop, Send and adding to a running reply](issues/03-composer.md)
- [04 The pot's state is visible from the first moment](issues/04-reply-status.md)
- [05 Gestures, tabs and the month view](issues/05-gestures-and-tabs.md)
- [06 One way of moving between pages](issues/06-transitions.md)
- [07 Settings: leaving, names and refresh rate](issues/07-settings-behaviour.md)
- [08 Pictures can be cropped and colours chosen freely](issues/08-pictures-and-colours.md)
- [09 The rest of the UI plan is checked and finished](issues/09-ui-gate-sweep.md)
- [30 A picture can be edited before it is sent](issues/30-edit-images-before-sending.md)
- [33 The app does not speak of a connection that is still being made](issues/33-connection-told-late.md)
- [34 Pictures in messages: part of the page in Work, sent pictures in Chat](issues/34-pictures-like-a-chat.md)
- [35 A link in a message opens after a look at its address](issues/35-open-links.md)
- [36 After Stop in a chat nothing runs by itself](issues/36-stop-in-chat.md)

**Work: folders, trash, files**

- [10 Folders are chosen, not typed](issues/10-host-folders.md)
- [11 Work without a project](issues/11-standalone-work.md)
- [12 Adding a host folder during a conversation](issues/12-folders-of-a-conversation.md)
- [13 Deleted things can be brought back for 30 days](issues/13-trash.md)
- [14 Large files up and down](issues/14-file-transfer.md)
- [15 Files in Work and Chat](issues/15-files-in-chat.md)
- [16 A page for all files](issues/16-files-page.md)
- [17 Commands that would erase everything](issues/17-destructive-commands.md)
- [31 Removing a workspace frees its place](issues/31-removed-workspace-frees-its-place.md)

**Pots, groups, notifications**

- [18 Pots answer like an assistant, in the user's language](issues/18-pot-answers.md)
- [19 Replying to a message](issues/19-quote-reply.md)
- [20 Pots find and reach each other](issues/20-pot-directory.md)
- [21 Everyone reads by default, or only when mentioned](issues/21-groups.md)
- [22 Pots open their own Work](issues/22-pot-standalone-work.md)
- [23 Roles for pots](issues/23-pot-roles.md)
- [24 Notifications for each chat](issues/24-notification-levels.md)
- [25 Notifications on Android without another app](issues/25-embedded-push.md)

**Devices, first run, news, export**

- [26 Lasting permissions for a device](issues/26-device-permissions.md)
- [27 A first run that sets things up](issues/27-first-run.md)
- [28 What is new, inside the app](issues/28-changelog-in-app.md)
- [29 Export](issues/29-export.md)

**Added on 2027-01-02, after the tickets above**

- [37 Small programs in Work can be operated](issues/37-programs-in-work.md)
- [38 A pot writes in its own folder without a question](issues/38-own-folder-below-a-link.md)
- [39 `git clone` into a folder below the workspace, on macOS](issues/39-clone-below-the-folder.md)
- [40 The questions of a host are in the user's language](issues/40-host-questions-in-the-users-language.md)
- [41 A short notice covers nothing that is in use](issues/41-notices-cover-nothing.md)
- [42 The chat node comes back after Docker restarts](issues/42-chat-node-after-docker-restarts.md)

"Roles for pots" and "Export" are the original M13; their details stay in
[polish.md](../polish.md).

The evidence labels are defined in [the spec of M12](../m12/spec.md#evidence-labels). A
feature has "Now" only where the present state matters.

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

- Goldens: look at every changed image, collapsed and opened, and compare it with
  [the design](../../docs/design/README.md). New screens have goldens at four widths, in
  both themes and both languages.
- New routes and fields are additive and announced in `GET /api/capabilities`.

## Approved with this plan

Tickets name the additive database steps they need. Agreeing to this plan approves those,
and the additive frames between Gateway and Node for folders and files. Any other change of
a schema, of `API_VERSION`, `NODE_PROTOCOL_VERSION` or a size budget needs a question first.

Numbers filled in while writing, used unless the owner says otherwise: messages of a row
are 3 px apart; pages move in 250 ms and out in 200 ms; up to 16 files with a message; a
zip of a folder up to 1 GiB; notices about space at 80% and 95%; the text on a chat's
button for the newest message appears after one screen.

## Not in this effort

Everything in [0.11.1](../v0.11.1/spec.md), quoting of messages between different chats,
clients for iOS, and import (P32).
