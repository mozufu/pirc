# Pot roles, export and the original M13

[Open work](README.md) · [Roadmap](roadmap.md) · [Pots](pots.md) · [Updates](updates.md)

The original plan of M13. On 2026-12-27 (P81) its open work moved into tickets; the two
steps below hold the details that their tickets point to:

- Step 1, pot roles, and step 2, export: [M13](m13/spec.md), tickets "Roles for pots" and
  "Export". Nothing in them may weaken an M9 contract.
- Step 3, the owner's trial: the owner's reports are tickets of M12 and M13. The UI plans
  under 3.1 to 3.3 stay in force; what is still open in them is the M13 ticket "The rest of
  the UI plan is checked and finished".
- Step 4, reliability and Web performance: M12, tickets 43 and 35. The list below
  stays as the record of what was measured.

## Step 1 — Pot roles

Many pots make the Chat list long. A **role** is a label the user gives pots, used
to filter the list. It has only a name and a text color.

Rules:

- A role grants nothing (pots.md, Invariant 4: only the permission settings grant)
  and is invisible to pots: it is not in any prompt, tool result or permission
  summary. It is presentation only.
- A pot has zero or more roles. Roles belong to the owner; names are unique per
  owner (compared case-insensitively after trimming), 1–24 characters. The color is
  one of the role tokens (step 1c), not a free value.
- Deleting a role removes it from every pot; the confirmation names how many pots
  carry it.

**1a Backend.** Tables in the Gateway database (indicative names):
`pot_roles` (`id`, `owner_user`, `name`, `color` (1–8), `position`, `created_at`,
`updated_at`, unique (`owner_user`, normalized name)) and `pot_role_members`
(`pot_id`, `role_id`, primary key on both, both `ON DELETE CASCADE`). Routes:
`GET/POST /api/pot-roles`, `PATCH/DELETE /api/pot-roles/{id}`,
`PUT /api/pot-roles/order`; a pot's roles are a `roles` array of IDs in the pot
create and update bodies and in pot reads; the pots list returns them so the Chat
list needs no extra request. A `pots=1` hint is sent on change. Capability:
`features.pots.version` is raised by one from the value M9 leaves (it is 1 today).

**1b Where the user sets roles.**

- New pot (E7–E9): on the first page under the name, a **Roles** row with chips of
  the chosen roles and **Add**, which opens a picker with every role and
  **New role** (name, color, live preview of the label).
- Pot settings (E23/E24): a **Roles** section with the same picker.
- Settings → Pots: **Manage roles**: list in display order (drag to reorder),
  rename, recolor, delete.

**1c Chat list.** The chips 全部/未讀/pots/群組 stay as they are. A **filter button**
(icon) at the end of the chip row opens a sheet:

- A check list of every role, plus **No role**; **Show all** clears it.
- With a selection, the list shows pots that have **any** selected role; the chip
  filter still applies on top (for example 未讀 + "研究" = unread threads of pots with
  that role). Groups are not affected by the role filter (P27).
- While a role filter is on, the button shows the number of selected roles and a
  line under the chips says "Showing roles: 研究, 生活 · Clear".
- The selection is kept per device (preferences), not on the Gateway.
- Pot rows show up to two role labels in their colors after the name, then "+n".
- Role colors: eight tokens added to `docs/design/tokens.json` (and generated into
  `pirc_ui` with `tool/generate_tokens.dart`), with light and dark values that meet
  4.5:1 contrast on the list background; the design handoff gets a short addendum
  (E-roles) with the sheet and the row.

**Done when:** Gateway tests for the routes and the invariant (no role text in any
pot prompt or tool result); widget tests for the filter combinations; goldens of the
new pot page, the picker, manage roles, the filter sheet and the filtered list at
four widths in both themes and both languages.

## Step 2 — Export

Decided (P32): this milestone builds **export only**. Pots export with their
settings and **without memory**. Import is not built; when it is, every imported
item is scanned by a review model as well as checked by the rules below (see
"Later: import").

Builds on the [M10 bundle format](updates.md#step-4--state-bundle-format-done-2026-12-09)
(`kind: export`): one archive with `bundle.json` and each item in the formats the
table lists: a human-readable copy (Markdown, CSV or iCalendar) where one is useful,
and a versioned machine-readable copy (JSON; CSV for usage), so a later import can
read it.

**What Settings → Data → Export offers** (P33; each item is a check box, and some
take a selection):

| Item                   | Contents                                                                                                                                                                                                                              | Format           | Default |
| ---------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------- | ------- |
| Pot settings           | Per pot or all: name, avatar, intro, personality, work description, responsibilities, roles, models and fallbacks, thinking, autonomy interval, trust preset; permissions as a readable reference (workspace and node names, not IDs) | JSON + Markdown  | on      |
| Conversations          | Direct threads, groups and pot DMs, with decision cards and their answers; per pot, group or all; a date range                                                                                                                        | Markdown + JSON  | on      |
| Memory                 | USER entries and pot notes, each with its origin and trust level (M9 step 4); separate from pot settings                                                                                                                              | Markdown + JSON  | off     |
| Usage                  | The usage ledger for a date range                                                                                                                                                                                                     | CSV              | off     |
| Activity               | The activity log for a date range                                                                                                                                                                                                     | CSV + JSON       | off     |
| Calendar and schedules | Reminders and scheduled runs                                                                                                                                                                                                          | iCalendar + JSON | off     |
| Settings               | Notification preferences, pot settings defaults, roles, model choices, update settings; no secrets                                                                                                                                    | JSON             | off     |

**Not in this export:** work-session transcripts (they must be fetched from each node); a
later step adds them as an item, off by default.

**Never exported as system data:** device tokens and pairings, provider keys and
subscription tokens, push keys, node tokens, browser profiles (they hold cookies),
and the M10 `snapshot` bundles. Export uses explicitly selected fields rather
than copying database tables, configuration or state directories. There is no
encrypted export exception; recovery uses the M10 snapshots. User-written text
may still contain private material pasted into a message or note; the confirmation
does not promise to detect or remove those secrets.

**How it runs:**

- Only the owner starts an export from an authenticated client; no pot tool can
  start or read one. A conversation or memory export needs a fresh management
  approval for the exact accounts, items, selections and date range, bound to
  the owner and requesting device or browser session. It uses the bound management
  grant of M10 ([updates.md](updates.md) step 6b, P48) with the `export_selection`
  binding. An ordinary paired token
  alone is not authority, and the approval must not be reusable for another job
  or a wider selection.
- The Gateway builds the bundle as an owner-scoped background job and shows
  progress. Only the authorized requester may download it (Android through the
  system file picker, Web as a download, macOS through a save panel). Recheck
  authority before download, including device revocation; no shareable bearer
  link. Keep the archive private until the client confirms a completed transfer
  or the 24-hour limit expires. An interrupted transfer does not count as success
  and may retry the same job if authorization is still current.
- A conversation or memory export is recorded in Activity and announced on the
  owner's other devices without its contents. The notice is an audit signal,
  not a substitute for approval or download authorization.
- **Share a pot** exports one pot's settings without permissions and models, for
  giving to someone else, with a reminder to check the personality text for personal
  details.

**Done when:** each item's machine copy (JSON, or CSV for usage) matches the stored
data and marked
system secrets never appear in an archive; a paired device without fresh
approval cannot export conversations or memory; changed scope, wrong owner or
device, expired approval and revoked device are rejected. Test interrupted
download, deletion after completion and expiry, and restart recovery or a
visible failure. Goldens cover the export screen at four widths.

**Later: import (not planned).** Notes for whoever designs it:

- A pot's personality, intro and work description go into its prompt, so a shared pot
  file is a way to plant instructions. Every text field is scanned by a review model
  with no tools (the M9 step 3b reader pattern), and the user sees the full text
  with the scan's findings before anything is saved.
- Rule checks come first: the bundle's hashes and schema, size limits, unknown
  fields refused.
- An imported pot starts paused, with reach `answer`, no work locations or DM peers,
  the Strict preset and autonomy review off, until the user sets each one.
- Imported notes keep their origin, are marked imported, and stay out of prompts
  (P26).

## Step 3 — Owner trial and polish

The owner uses the release candidate on Android, Web and macOS. Each item they report
becomes a numbered sub-step here (3.1, 3.2, …) with its screen, the expected
behavior and its test or golden. Items that change a contract or a design decision
go to the owner first.

**Done when:** the owner marks the list complete.

### 3.1 — Flutter interaction and visual consistency

[Implementation plan and baseline](app-ui-consistency.md) (P0–P3). Apply the
[styling gate](app-ui-consistency.md#ui-gate) to **all** UI work, even where there
is no mockup. Start with F sources, motion tokens, styled controls and the connection frame.
After P1-1, verify Back on an
Android phone and a portrait tablet before continuing with the side pane and drawer.
The baseline checks are not acceptance of the proposed changes.

### 3.2 — Pot appearance, chat motion and interaction details (P72)

[F implementation plan](app-ui-f.md) owns the combined order for 3.1 and 3.2,
including Gateway/client dependencies, long-message folding, per-reply stop,
four layouts, real-device evidence and design references. Use the owner overrides
there before applying any handoff defaults. Keep the G1 stop in 3.1.

### 3.3 — First-run onboarding and first usable chat (owner-approved proposal)

[First-run plan](app-ui-f.md#11-first-run-onboarding-and-first-usable-chat)
(§11, [stage order](app-ui-f.md#2-merged-execution-order)). **Stage 2b and G2
accepted by the owner on 2026-12-18. Stage 3b awaits device review.**

- **Stage 1 before G1:** style only existing pairing controls, fields, notices and
  keyboard fit under the UI gate and P0-2d using existing behaviors; keep v1 link
  paste/scan/deep link, optional v2/approval states, widget keys and protocols/gates
  until M11 and P1-1e's pairing route exemption. No new composition, inline
  expansion, help sheet or startup flow yet.
- **Stage 2b after owner G1 gate:** lightweight welcome only on first native launch
  (brand visual, short copy, Get started; optional styled preferences sheet),
  direct re-pair, coherent one-primary-action pairing screen with scanner primary
  on supported mobile and manual inline keyboard-aware entry on desktop/no scanner,
  help and deployment docs, deep links skip intro and require explicit confirmation
  without auto-pairing or leaking tokens, real-status success, no permission
  cascade, and a first-use Chat empty state that opens the existing new-pot flow
  without overriding account data or the first tab. Web has no native pairing gate.
- **Stage 3b after stage 3/G2:** connect F avatar illustration and motion (gentle
  idle blink, no work breathing; thinking/awaiting/success/failed semantics;
  reduced/off static). Success appears only after the saved pairing connects.
- **Acceptance:** light/dark, locale, keyboard/resize tests and goldens in the
  existing `apps/app/test/first_run_test.dart`, `first_run_golden_test.dart` and
  the affected existing pairing/connection/chat/locale/preferences tests; no
  protocol, capability or unapproved storage change. Resolve the open questions in
  [§11.5](app-ui-f.md#115-open-questions) where needed before implementation. Do
  not mark this item done before the stage gates and owner review.

## Step 4 — Reliability items from M9

Behavior the M9 review checked that is about reliability, not security; each
lands with its test.

1. Gateway database work holds no lock while it waits on blocking I/O, so one slow
   request does not stall the others.
2. The Gateway waits for a Node longer than the Node's own drain limit, so a Node
   that drains in time is never reported as timed out.
3. A Node's outbound queue to the Gateway is bounded and applies back-pressure.
4. Deadlines shared between hosts never compare one host's wall clock with
   another's.
5. Background sweeps are supervised: a sweep that fails is logged and started
   again.
6. A reauthorization reaches the Node in step with the Gateway's record; when the
   notice fails, the next automatic install is not refused silently.

**Done when:** each item has its test, or the owner accepts it with a reason.

### Web performance, from M11 step 14

Found on 2026-12-24 on an Apple M4 (headless Chrome 159, release bundle
`0.11.0-dev.2`, `scripts/e2e/web-perf.mjs`). None of these is measured on a phone.
Traces are not committed; each run keeps one for every window with a task over
50 ms. The owner accepted the Web app's performance for 0.11.0 on 2026-12-24 from
using it on their phone, so none of these holds 0.11.0 back; whether each is fixed
here is still open. The numbers are in [roadmap.md](roadmap.md), M11 step 14.

7. Where the browser's language is not Traditional Chinese and the app's is, every
   font slice loads in the background and each registration lays all text out again.
   Switching an English browser to Chinese: about 95 tasks over 50 ms (the longest
   84 ms) and about 200 font files. Rerun:
   `node scripts/e2e/web-perf.mjs --target desktop --locales en`.
8. In the English interface, Chinese messages make the engine fetch Simplified
   Chinese, Korean and Japanese fallback slices while the user scrolls and types:
   frames of 40 to 60 ms, and one of 275 ms in one of three passes (cause not found;
   the task is all script). Rerun as for item 7.
9. The service worker copies both CanvasKit builds after the first frame, and a
   browser uses only one. The copy is 12.8 MB compressed, `main.dart.js` included.
10. The search field's cancel button is measured with a text style that lacks the
    theme's fallback families (`apps/app/lib/src/search_scaffold.dart`). Read in the
    code, not measured; the same class of defect as the composer's, fixed in step 14.
11. A browser set to Traditional Chinese loads only the font slices of the interface. The
    first character from another slice makes the engine fetch it and lay all text out
    again: one frame of 116 to 126 ms while typing, up to 535 ms with the CPU slowed 4
    times. A WebAssembly build had no long task there in a spike; the service worker and
    the Web checks do not cover such a build yet.
12. Opening or closing the keyboard rebuilds and lays out the visible messages: frames of
    up to 111 ms with the CPU slowed 4 times and an imitated keyboard. The first frames
    of a scroll reach 89 ms there.
