# pirc 0.11.0 roadmap

[Open work](README.md) · [Pots](pots.md) · [Usage](usage.md) · [Client](client.md) · [Design (E)](../docs/design/README.md)

Milestones run in order. A step is one or a few commits that leave `main` building and
are pushed on their own. Each step lists **Done when** (the evidence needed) and
**Deletes** (what goes away). Statuses use the four states: design, code,
acceptance, activation.

## Status

| Milestone                                                             | Design   | Code        | Acceptance | Notes                                                                                                                                                                                                            |
| --------------------------------------------------------------------- | -------- | ----------- | ---------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| [M0 Unify the working tree](#m0-unify-the-working-tree)               | complete | complete    | n/a        | `e1a08db9`, `162c113b`                                                                                                                                                                                           |
| [M1 Plans reset](#m1-plans-reset)                                     | complete | in progress |            | steps 1–3 done (`287f1152`, `a165ee7a`, retirement)                                                                                                                                                              |
| [M2 Backend baseline](#m2-backend-baseline)                           | complete | complete    |            | 6 moved to M4; 88 conformance tests set aside until M4.11                                                                                                                                                        |
| [M3 Usage ledger](#m3-usage-ledger)                                   | complete | complete    |            | P20; steps 1–4 done, step 5 is built with pot budgets in M4                                                                                                                                                      |
| [M4 Pots backend](#m4-pots-backend)                                   | complete | complete    |            | steps 0–13 done; 232 conformance tests on Linux                                                                                                                                                                  |
| [M5 Client foundation](#m5-client-foundation)                         | complete | complete    |            | `f81ba7fd`…`f2fed4aa`; CI green at `02f1ad55`                                                                                                                                                                    |
| [M6 Work and settings screens](#m6-work-and-settings-screens)         | complete | complete    |            | finished after review; 12 rewritten; Memory panel removed                                                                                                                                                        |
| [M7 Pots screens](#m7-pots-screens)                                   | complete | complete    |            | steps 0–14 done; goldens of every E screen at four widths                                                                                                                                                        |
| [M8 Android cutover](#m8-android-cutover)                             | complete | complete    | passed     | Step 9 merged in `34a49c41`; Client, signed APK and Check passed. Owner passed A–F; optional G1 not recorded as passed.                                                                                          |
| [M9 Security review and hardening](#m9-security-review-and-hardening) | complete | complete    | passed     | [security.md](security.md); steps 0–10 done; every finding fixed, accepted or moved; real-model check passed                                                                                                     |
| [M10 Versions and updates](#m10-versions-and-updates)                 | complete | complete    | passed     | [updates.md](updates.md); M10A dry run passed with `v0.11.0-dev.2`; Compose and native updates tested on CI; owner passed 2026-12-18; P66/P69/P70 shipped before 0.11.0, device checks of dev.3/dev.4 in M11     |
| [M11 Web and macOS cutover](#m11-web-and-macos-cutover)               | complete | complete    | closed     | P34, P74, P75; `v0.11.0-alpha.1` published 2026-12-26; the owner accepted pairing v2 on their phone and closed M11 the same day; device checks without a record are in [Carried-over items](#carried-over-items) |
| [M12 Bug fixes and stability](#m12-bug-fixes-and-stability)           | complete | complete    | closed     | [m12/spec.md](m12/spec.md), 47 tickets (P81); closed by the owner 2026-12-30; shipped in `v0.11.0-alpha.2` (2026-12-31)                                                                                          |
| [M13 Experience and new features](#m13-experience-and-new-features)   | complete | in progress |            | [m13/spec.md](m13/spec.md), 32 tickets (P81); stages 1–8 of the UI plan are on `main`                                                                                                                            |
| [M14 Release](#m14-release)                                           | outline  |             |            |                                                                                                                                                                                                                  |

**Renumbered on 2026-11-28 (P21).** M9, M10 and M13 were inserted; the former M9
(Web and macOS cutover) is now M11, the former M10 (Embedded Tailscale) M12 and the
former M11 (Release) M14. This folder uses the new numbers, and M9 step 0 updated
source comments and documents outside `plans/` written before that date.

"Outline" milestones get their detailed steps written (rule P12) before they start,
using what the earlier milestones produced.

**Planned again on 2026-12-27 (P81).** M12 was Embedded Tailscale and is now bug fixes and
stability. Tailscale is the last ticket of [0.11.1](v0.11.1/spec.md). Older text that says
"M12" for Tailscale means that ticket.

---

## M0 Unify the working tree

Done. The repository root is the active tree on `main`, tracking `origin/main`. The
old `.worktrees/flutter-web-parity` checkout was removed after its caches (`target/`,
`node_modules/`, Flutter/Gradle state, `.pirc/` test tools, `DEPLOY.md`, pending
snapshots) were moved into the root. The Flutter 0.5 prototype and the design-C
handoff are no longer kept in the repository; their working copies and the October
local test environments are outside it, beside the repository.
The direction-E handoff is in [`docs/design/`](../docs/design/README.md). Branches
whose commits were all in `main` were deleted.

---

## M1 Plans reset

Goal: one current specification; nothing in `plans/` that an agent could mistake for
a current instruction.

1. **New entry point and specifications.** `plans/README.md`, `roadmap.md`,
   `pots.md`, `usage.md`, `client.md`.
   Done when: pushed; Prettier passes on the new files.
2. **Extract still-valid contracts.** Create `docs/architecture/contracts.md`
   (current behavior and invariants only, no diaries) from these sources:
   - `unified-completion-contracts.md`: C1 durable operation authority, C2 revocation
     evidence, C3 cancellation/installation/trusted notices, C4 read model and
     recovery, C7 context/deletion/memory/content, the parts of C9 that are not about
     old-version compatibility, and the reservation rules of C8 (which move to
     [pots.md](pots.md#budgets-and-the-causal-root) instead).
   - `conversation-execution-contracts.md`: capability composition, overlapping
     permissions, Node switching, archive/delete/leave, saved content vs live file
     links. Drop the pots section (replaced by `pots.md`).
   - `execution-isolation.md`, `checkpoints.md`, `folder-grants.md`,
     `transition-installation.md`: the invariants and the open acceptance gaps (for
     example native Linux sandbox, device acceptance), not the implementation logs.
   - `mobile.md`: the rendering tier list and known renderer limitations move to
     `client.md`; everything else is history.
   - `plans/README.md` sections "Existing work and acceptance backlog", "Manual
     validation", "Accepted limitations", "Watch, do not build yet" and "Memory
     integration": keep items that survive the rewrite (check each against P1–P12),
     as a short list in `roadmap.md` under [Carried-over items](#carried-over-items).
     Done when: every extracted invariant names its source section; the owner has seen
     the list of items dropped as obsolete.
3. **Retire the old plan files.** Delete every file in `plans/` other than the five
   above, including `plans/pots/`. Record the last commit that contains them in
   `docs/development/historical-records.md` with `git show` examples, as that file
   already does for earlier retirements.
   Deletes: about 14,000 lines of plans.
4. **Fix drifting facts.** `README.md`, `docs/` and `apps/*/README.md` must not state
   schema versions, test counts or protocol numbers as prose; link to the constant in
   the code instead. Remove statements that only describe pirc 1 behavior once the
   matching milestone lands (tracked per milestone, not here).

---

## M2 Backend baseline

Goal: the backend speaks only the new flows, reports one capability document and
starts from a fresh schema. Old clients may break (P13); they are replaced in M6–M11
and not patched in the meantime.

1. **Delete legacy creation and the first-send gate.**
   - Gateway: `POST /api/sessions` (`routes::create_session`), the `PIRC_FIRST_SEND`
     setting (`pirc-config` `first_send`), `client::require_enabled`/`disabled()`,
     `canSubmit`'s rollout term; first-send is always enabled.
   - Node: `POST /api/sessions` (`app.rs` `create_session`) once its callers moved.
   - Move `dispatch::start_session` (`crates/pirc-gateway/src/dispatch.rs`, used by
     delegations and schedule runs) to an internal entry of the Node's
     `session_creation` module: no client draft, no first-message admission; the
     caller then delivers its message with the existing `deliver`. Pots dispatch keeps
     its own path until M4 replaces it.
     Done when: gateway and node unit tests for creation, delegations and schedules pass.
2. **Delete the unversioned command branch.** Every command carries
   `expectedBinding`; `routes::command`'s legacy relay branch and its tests go.
3. **Delete other legacy switches.** `PIRC_LEGACY_HOST_TERMINALS` and the unreviewed
   host-shell path; the legacy workspace `kind` field (Gateway `routes.rs`, Node
   `app.rs`). `x-pirc-account` stays optional: it is an account fence that
   WebSocket upgrades cannot carry, not a legacy switch.
4. **One capability document.** `GET /api/capabilities` returns
   `{ apiVersion, server, features: { <name>: { supported, enabled, version } } }`.
   Clients send `X-Pirc-Client: <app>/<apiVersion>`; an unaccepted `apiVersion` gets
   `426 client_upgrade_required` with a readable message. This replaces
   `GET /api/conversation-submissions/capabilities` and the
   `x-pirc-first-send-contract` header. Environment switching keeps its
   server-enforced `PIRC_ENVIRONMENT_SWITCHING` gate, reported here. `/api/health`
   keeps only liveness.
5. **Fresh schema baseline.**
   - Before deleting the chain, a temporary test builds a database through the old
     chain and compares the normalized `sqlite_schema` with the new baseline; it is
     removed once it passes.
   - Gateway: final `CREATE` statements only (rewrite the rename/recreate SQL such as
     `conversation_bindings/transitions/installation.sql` and the `ALTER`s in
     `attachments.sql` and `calendar/schema.sql`); version `1100`. Node: same,
     version `2100`. The checkpoint journal keeps its own version.
   - Any other `user_version` is refused at startup: "This state directory was created
     by an earlier pirc. pirc 0.11.0 cannot read it; move or delete `<dir>`."
   - Delete `MIGRATIONS`, `migrate()`, fence-only steps, TypeScript-era detection,
     the `remove_*.sql`/`test_remove_*.sql` files and the migration tests; rewrite the
     few fail-closed tests that used downgrade helpers to drop the table directly.
   - `docs/deploy/upgrades.md`: starting 0.11.0 from 0.10.x or earlier needs fresh state directories.
     Deletes: about 3,000 lines.
6. **Legacy observational-memory archive: removed in M4 step 10c-2.** The legacy
   per-session ledger, panel, serializer and settings are gone; the workspace
   ledger, text/time helpers and mirroring that live workspace memory needs stay
   in `crates/pirc-agent/src/features/memory/`.
7. **Security defaults without a transition.**
   - The Gateway refuses to start without `PIRC_PROXY_SECRET` unless
     `PIRC_PROXY_SECRET_REQUIRED=false` is set; development scripts and
     `.env.example` set it explicitly, documented as development-only.
   - Management grants become `devices:read`, `devices:revoke` and `devices:pair`,
     each with its own confirmation text; pairing says it adds a long-lived device and
     shows its lifetime.
8. **Old-client code that only served deleted paths** is not edited; `apps/web` and
   `apps/android` are deleted wholesale in M8/M11 (`apps/web` done 2026-12-10).
9. **Conformance and CI repair.** Done: the conformance suite is verified on Linux
   through a temporary survey workflow, 193 tests pass. Device-token requests send
   `X-Pirc-Client`; follow-up commands name their binding; chat workspaces are
   created by `mode`; side-request snapshots gained only their `purpose`. 88 tests
   that create sessions through the removed `POST /api/sessions` carry explicit
   ignore reasons for the rewrite and are rewritten in M4 step 11; the passing floor is
   185 until then (`scripts/conformance-accounting.ts`). The Linux sandbox tests
   compile again and the Nix vendor hash is current.

---

## M3 Usage ledger

Specification: [usage.md](usage.md). Steps:

1. Keep pricing in the model catalog (`scripts/model-catalog.ts`, `catalog.json`,
   `crates/pirc-llm-types` `Model.cost`), with a pricing revision.
2. Record one `usage_events` row per model request at the Gateway's inference
   completion (`nodes.rs` `start_inference`), including failures with partial usage.
3. Attribute each request to an actor (user, pot, schedule, delegation, title/
   classifier side requests) and a causal root.
4. Aggregation queries and `GET /api/usage/*` endpoints.
5. Budget admission hook: built with the pot budgets in M4 (reservation against
   the pot, the causal root and the owner caps, as [usage.md](usage.md#budget-admission)
   describes), so no unused code lands before its caller.

---

## M4 Pots backend

Specification: [pots.md](pots.md). Each step is one or a few pushable commits; each
lists what it builds on. Gateway code lives in a new `crates/pirc-gateway/src/pots/`
(after step 0 frees the name); pot tools reach the Gateway through the existing
agent-operation channel (`agent_ops.rs`, `pot.*` operations), which already checks
that a session can only act as itself.

0. **Remove the model-free pots tracker.** Gateway `src/pots/` (routes, store,
   execution sweep, `node_events` hook, `pots_*` tables), Node `pots.rs` and
   `pots_tests.rs` (dispatch ledger, `pots_dispatches`, `require_generic_input`), the
   `pots_request` link frame and `PotsRequest`/`PotsOperation`/`PotsControl`
   (link protocol 17), conformance `pots.rs`, `docs/guides/pots.md` (replaced by a
   short note pointing to `plans/pots.md`). Keep, generalized: a client-replayable
   route can never mint backend provenance (`app.rs` delivery filter), now for the
   `pot-*` custom message types.
   Done when: workspace builds, gateway and node unit tests pass, no `pots_` table
   remains.
1. **Schema and store.** `pots/schema.sql` with the pot tables of
   [pots.md](pots.md#data-model) (threads, activity, approvals, handovers and the
   de-duplication tables arrive with the steps that use them) (real columns, revisions, finite defaults), and
   `pots/store.rs` with typed rows and transactional create/read/update by section
   (`profile`, `work`, `permissions`, `models`), pause/resume, owner-wide settings.
   Limits: 32 pots per owner, 200 threads, message bodies 32 KiB.
   Done when: store tests cover create-all-sections-at-once, revision conflicts,
   default limits never absent, and owner scoping.
2. **CRUD API and events.** `GET/POST /api/pots`, `GET/PATCH /api/pots/{id}`,
   `POST /api/pots/{id}/pause|resume`, `GET/PATCH /api/pots/settings`; capability
   `features.pots`; `/api/events` change kind `pots`. Validation: work models must be
   in the catalog the Gateway serves; locations must be owned workspaces/projects.
   Done when: HTTP tests for each route, including device tokens and foreign owners.
3. **Runtime on the chat node.**
   - Node: a `pot` mode (`crates/pirc-config/src/modes/pot.md`) and a `pots`
     workspace on the chat node whose sessions each get a private directory, like
     today's chat workspace. The chat mode stays until step 10.
   - Gateway: a pot's session is allocated through the internal creation entry
     (M2.1) when its first wake is delivered (or again if the session is gone);
     deleting a pot deletes the session (step 10).
   - Prompt: the agent asks `pot.context` (new agent operation) at start and per
     wake; the Gateway returns the personality, intro, work description,
     responsibilities, a permission summary and the user's display name. Pot ID comes
     from the session mapping, never from the agent.
   - Wakes: a per-pot queue table; the Gateway delivers one wake at a time with
     `deliver` and custom type `pot-wake` (source, thread, causal root, payload). The
     next wake waits for the run to settle (node events already report it).
   - Replies: when a wake's run settles, the Gateway reads the final assistant text
     and stores it as the pot's message in the wake's reply thread.
     Done when: a conformance-free integration test with the fake model drives one
     wake end to end through Gateway and Node unit harnesses; pause stops delivery.
4. **Threads and messages.** Tables from step 1; `GET/POST /api/threads`,
   `GET /api/threads/{id}/messages` (paged), `POST /api/threads/{id}/messages`
   (mentions, user-only `all`); routing rules (host, `@pot`, DM rules); the
   `pot.message.send` operation; events kind `threads`. Each delivered message
   becomes a wake of the addressed pot.
5. **Activity and point of view.** Writes from every earlier step go through one
   `activity::log` (landed first, with the `pot_activity` table and `activity=1`
   hints, so parallel steps can write activity); `GET /api/activity` with filters and paging; `GET /api/pots/{id}/view`;
   retention sweep.
6. **Work dispatch and model approvals.**
   - 6a. _Model approvals_ (independent of step 5; may land first): the
     `model_approvals` table, a store to request, list, answer and consume an
     approval, `GET /api/model-approvals` ("Needs you" listing) and
     `POST …/{id}/answer` (deny, deny with reason, allow once); a reason is posted in
     the pot's direct thread; every answer wakes the pot (source `approval`);
     `approvals_changed` hints. "Allow once" is consumed by exactly one start.
   - 6b. _Work dispatch_: operations `pot.work.open`, `pot.work.send`,
     `pot.work.status`; work sessions created through the internal entry with a
     `pot-instruction` delivery that renders as "From <pot>" (backend provenance
     only); at-most-once delivery with an uncertain state; an `ask` model goes
     through 6a before the session starts.
7. **Autonomy and the pot's models** (parallel to 5 and 6b; code in
   `pots/autonomy.rs` and `features/pot/autonomy.rs`).
   - Models: the pot's primary model and thinking level are applied to its session
     when it is allocated and before each wake if they changed; on a retryable
     failure before any output the agent retries the current model through the
     normal delays (2 s, 5 s, 15 s) and then moves to the next fallback for that run
     (as role fallback does) and reports it (`pot.fallback`), logged as `fallback`.
     The fallback is temporary: the next wake starts on the configured primary again,
     ignoring stale `active_fallback` reporting.
   - Review timer: with `autonomy_interval_s` set, a pot not engaged since
     `last_engaged_at + interval` gets a `review` wake (`next_review_at` in
     `pot_runtime`, driven by the pots sweep); user messages, assigned work and
     non-review wakes set `last_engaged_at`.
   - Tools and operations: `set_autonomy` (`pot.autonomy.set`, interval or off,
     reason, logged `autonomy_changed`), `remind_me` (`pot.reminder.create`: a
     `pot_reminders` row delivered as a `reminder` wake at its time; at most 50
     pending per pot; logged `reminder_set`), `set_thinking` (`pot.thinking.set`,
     only with `thinking_auto`, logged `thinking_adjust`).
     Done when: Gateway tests for each operation and the review timer (due, not
     due, off, engaged recently), agent tests for the tools and the fallback report.
8. **Budgets, causal roots and the loop guard.**
   - 8a. _Admission and budget tools_ (parallel to 5, 6b and 7; code in
     `pots/budget.rs`, `usage/admission.rs`, `features/pot/budget.rs`). Requests
     from a pot's session are attributed `actor_kind='pot'`. Before each such
     request the inference path reserves an upper bound against the pot's caps and
     the owner caps in one transaction (usage.md, Budget admission) and refuses with
     `budget_exhausted` (`pot|owner`, `tokens|money`); completion reconciles.
     An exhausted pot's model wakes wait. `budget_status` (`pot.budget.status`) and
     `budget_request` (`pot.budget.request`, table `budget_requests`, one open per
     pot; `GET /api/budget-requests`, `POST …/{id}/answer` with approve, approve
     another amount, deny; a system message in the direct thread; the answer wakes
     the pot; logged `budget_request`/`budget_exhausted`).
     Done when: the acceptance cases of usage.md (concurrent requests near a cap,
     subscriptions without API-equivalent accounting, price change) pass as
     Gateway tests.
   - 8b. _Causal roots and the loop guard_ (after 6b and 8a; code in
     `pots/roots.rs` and `pots/guard.rs`). `causal_roots` (origin, depth and fan-out
     limits from `pot_settings`, money and token budget, spent and reserved, state
     `active`/`suspended`/`stopped`, last progress). A root starts at a user message,
     an observed event, a review or a reminder; every wake, pot message and work
     start it causes carries it with its depth (`pot_wakes` gains `depth`;
     `pot_works` gains `causal_root`). A wake past the depth limit, or past the
     fan-out of the wake that caused it, is not queued and the sender is told.
     Admission also reserves against the root's budget, so parallel children cannot
     overspend it. Loop guard rules 2–5 of [pots.md](pots.md#loop-guard) (rule 1,
     handovers, comes with 10a): progress is recorded by the backend (a work run
     finishes, a pot's message lands in a direct or group thread, a decision is
     answered, an observation is noted); repeats of the same structured purpose and
     no-progress streaks per root and per pot pair suspend the root; rate ceilings
     delay delivery first. A suspended root delivers nothing, posts one
     `loop_guard` card (`GET /api/causal-roots/{id}`, `POST …/{id}/resume`,
     `…/stop`), and is logged `loop_guard`; a pot cannot lift it.
     Done when: the four loop-guard tests of pots.md and the depth/fan-out cases
     pass.
9. **Observation and de-duplication** (L0–L3 of [pots.md](pots.md#observation-and-de-duplication);
   code in `pots/observe.rs`, tools in `features/pot/observe.rs`).
   - 9a. _Events and observations._ `obs_events` (L0: owner, source kind and ref,
     condition, occurrence; unique; no content) and `obs_targets` (which pots an
     event reached, and whether through a lead scope). Session sources: a run that
     finishes or starts waiting for the user (the live-activity transitions in
     `node_events.rs`) in a session the pot observes directly, through its
     workspace or through its project. Never the pot's own session, any pot's own
     session, or work the pot coordinates. Each matched active pot with reach
     `observe` or `work` gets an `event` wake. Tools `observe_note(eventId, note,
evidence?)` (L1 `obs_observations`, one per pot and event, only for events that
     reached the pot) and `observe_read(eventId)` (the session's name, run status
     and last answer, read only).
   - 9b. _More sources._ Schedule runs that finished (scope `schedules`, all of the
     owner's schedules) and calendar events starting within 30 minutes (scope `calendar`),
     polled every 30 seconds; the L0 unique key makes polling idempotent.
   - 9c. _Notifications and dispatch._ `observe_note(…, notify: true)` creates the
     event's single L2 `obs_notifications` row: from the lead pot when the event
     reached one through a lead scope (others' notes are attached, they cannot
     notify), otherwise one merged notification listing every observer's note.
     `GET /api/observation-notifications?state=`, `POST …/{id}/read`,
     `notifications_changed` hints, logged `forwarded_to_user`. L3: `work_open`
     with `eventId` claims the purpose (target workspace, `work_open`, event) in
     `obs_dispatches`; a second pot is refused with who handles it and may add
     notes; a failed start or a take-over releases the claim.
     Done when: the pots.md acceptance case (two pots observing one event: two L1
     rows, one L2 notification, one L3 dispatch) passes, plus scope, exclusion and
     lead tests.
10. **Handover, delete and the old assistant.**
    - 10a. _Handover, archive and delete_ (pots.md, Handover…; code in
      `pots/handover.rs` and `pots/retire.rs`).
      - Items of a pot: responsibilities, pending reminders, open works it
        coordinates, groups it hosts. Fit against the receiver at proposal and again
        at apply: to a pot, a work is `ok` only with a `write` location for it and
        the `work` reach, a host role only for a member, a responsibility is
        `narrowed` when the receiver's reach is lower; to the user, works are taken
        over and the rest `stop`s. Nothing grants permissions.
      - `pot_handovers` and `pot_handover_items`; `POST /api/handovers` (the user),
        `handover_propose` (`pot.handover.propose`, a `handover` card),
        `GET /api/handovers`, `POST …/{id}/confirm` with the revision, `…/reject`.
        Applying moves what fits, wakes the receiver (`handover`), logs `assign`.
        Loop-guard rule 1: a pot may not hand an item to a pot that held it within
        `handback_cooldown_s`; the user may.
      - Retire: `POST /api/pots/{id}/retire/preview` and `…/retire` with the mode
        (`archive` or `delete`), the revision and a target per item (pot, user or
        none), applied in order: hand over, drop what has no target, fail queued
        wakes, then archive, or delete the pot's session and the pot. A deleted
        pot's activity, messages (`author_name`) and direct or DM threads keep its
        name until the owner's activity retention.
    - 10b. _Remove the assistant chat mode and delegations_: the `chat` mode and
      the `chats` workspace, `SOUL.md`/`CHAT.md` and `/api/assistant/prompts`,
      chat projects and project links, delegations and the mode's
      `delegate`/`delegate_target`. The chat node stays as the pot host (the
      `assistant_node` claim remains). Conformance tests of removed features go
      with step 11.
    - 10c. _Pot memory and the legacy memory_ (two parallel parts).
      - 10c-1. _Pot memory_ (`pots/memory.rs`, `features/pot/memory.rs`):
        `pot_memory` notes keyed by pot (deleted with it; P8, recall never crosses
        pots), with revisions and a per-pot size budget. In the pot mode,
        `memory_note` (`pot.memory.note`: add, update, remove with the base
        revision) and `memory_search` (`pot.memory.search`, the pot's own notes);
        `pot.context` adds the notes, frozen per run. `GET /api/pots/{id}/memory`
        and `DELETE /api/pots/{id}/memory/{entryId}` let the user read and forget
        them. Pots still read the user-approved USER entries; they never write the
        user's memory.
      - 10c-2. _Legacy session memory_: remove the legacy session observational
        memory in `crates/pirc-agent/src/features/memory/` (keep what workspace
        memory uses) and delete `docs/architecture/legacy-observational-memory.md`.

11. **Conformance rewrite.** Done: a harness helper starts conversations through
    first-send (`crates/pirc-conformance/src/first_send.rs`); the 83 set-aside tests
    run on it; tests of the features removed in step 10 are deleted. Linux run: 231
    passed, 0 failed, 10 ignored (5 live-client acceptance runs, the Gateway user
    memory replaced by pot memory, 4 terminal cases that need an isolated-terminal
    backend). The passing floor is 231: the removed features took about 30 passing
    tests with them.
12. **Client names** (owner request, 2026-11-25). Every client that takes control
    has a name the other clients can show ("Controlled by <name>", the devices
    list, later "handled on <name>"). A `clients` table (owner, `clientId`, device,
    name, user agent, last seen) is filled when a client acquires or keeps control.
    A paired device is named by its device record; a browser by the name it sends
    (`clientName`), else one read from its user agent ("Chrome on macOS").
    `GET /api/sessions/{id}/control` adds `holder` (name, kind); `GET /api/clients`
    lists the owner's clients for resolving `clientId`s in events;
    `PUT /api/clients/{clientId}` renames a browser; `GET|PATCH /api/device` lets a
    paired device read and rename itself (no management grant: it is its own
    record). The app adds the name to Settings (this device) and shows it.
13. **Working from several devices** (owner decision, 2026-11-25). Control is
    split in three:
    - Any of the owner's devices, without control: read, answer a question (the
      node keeps the first answer; the others are told who answered) and Stop.
    - Sending takes control: a device without it takes it when it sends; when the
      holder acted in the last 30 seconds the app asks once first. The control
      read gives the holder's `lastActionAt`.
    - Explicit control stays for terminal input, browser takeover, switching the
      host and checkpoint recovery.
      A question records how it ended (`answered` with the answering client and
      time, `cancelled` by the agent or a Stop, `expired`, `stale` after a runner
      restart) in its `interaction_answered` event, and snapshots keep questions that
      ended in the last 10 minutes, so every device shows what really happened
      ("Answered on Pixel 9 at 10:32") instead of guessing "handled elsewhere".

---

## M5 Client foundation

Specification: [client.md](client.md). The client work touches only `pubspec.yaml`
(root), `apps/app`, `packages/`, `apps/android`, `flake.nix` (Web artifacts for
the Nix Flutter), `.gitignore`, `android.yml` and a new CI workflow; it runs beside
the backend milestones. Flutter comes from the Nix shell (`nix develop`, Flutter
3.44.4); Android builds need `ANDROID_HOME` set to a local SDK. Each push runs
`flutter analyze` on the touched members and their fast tests.

1. **Workspace layout.**
   - Root `pubspec.yaml` declares a pub workspace (Dart ≥ 3.6) with the members
     `apps/android`, `apps/app`, `packages/pirc_render`, `packages/pirc_render_document`
     (added in step 2), `packages/pirc_client` and `packages/pirc_ui`. Every member has
     `resolution: workspace`; one `pubspec.lock` at the root replaces
     `apps/android/pubspec.lock`, so all members share the old app's pinned versions
     (`csslib`, `flutter_math_fork`, `flutter_svg`, …).
   - `apps/app`: `flutter create --platforms android,web`, package `pirc_app`.
     Gradle product flavors `standard` (`org.mozufu.pirc`) and `tailscale`
     (`org.mozufu.pirc.tailscale`, through `applicationIdSuffix`), dimension
     `network`. Dart reads `bool.fromEnvironment('PIRC_TAILSCALE')`; a startup check
     refuses a build whose define does not match the flavor (the flavor is passed to
     Dart through `appFlavor`). The old app stays `dev.pirc.mobile.preview`, so both
     install side by side.
   - Packages start empty with a library file, `analysis_options.yaml` and one test.
     Done when: `flutter pub get` at the root resolves; `flutter analyze` passes for
     `apps/android` and `apps/app`; `flutter build apk --debug --flavor standard
--dart-define=PIRC_TAILSCALE=false` and `flutter build web` succeed for `apps/app`.
   - Added later in M5 (owner decision, so M6 screens can be built and tested
     natively): the macOS scaffold, `flutter create --platforms macos`. Bundle ID
     `org.mozufu.pirc`, product name `pirc`, deployment target 12.0 (the lowest Xcode
     27 accepts); App Sandbox on, `network.client` in both entitlement files, no
     `network.server` in Release, no Keychain groups. macOS has only the standard
     build: with no flavor, `PIRC_TAILSCALE=true` is refused, as on Web. It uses the
     `dart:io` transport adapter. The Nix Flutter needs `macos` in the flake, and
     `flutter build macos` there needs a writable copy of the engine artifacts
     (`lipo` rewrites the framework, store files are read-only) and the shell's
     `DEVELOPER_DIR`/`SDKROOT` unset.
2. **Rendering package** (inventory and order in
   [client.md](client.md#rendering)). Every sub-step keeps `apps/android` analyzing:
   1. _Break the cycle inside `apps/android`._ `rendering/` imports six `live/` files
      (`document_background_image`, `remote_content_gate`, `html_media`,
      `html_file_picker`, `document_object_urls`, `document_navigation_state`). Add a
      `RenderHost` (inherited widget) in `rendering/render_host.dart` with interfaces
      for the image loader and held-image policy, media factory, file picker, object
      URLs, background images and the document scope; `live/` implements them and the
      old app installs its implementation above `MaterialApp`. Gateway-free widgets
      among those files (the held-image gate, media boxes) move into `rendering/`.
   2. _Inject localization and theme._ `rendering/render_l10n.dart` gives the package
      its own `tr(source, [values])` with the same signature, which calls an
      injectable `RenderLocalizations` delegate; the 82 files change only their
      import. The package owns an en/zh-TW catalog of its 958 strings
      (`lib/src/l10n/*.json`, `tool/generate_l10n.dart`; 23 have Chinese source
      text), and its default delegate reads `RenderL10n.language`. The old app installs
      a delegate backed by `AppI18n` in `main()` and in `test/flutter_test_config.dart`.
      The seven `PircColors` users read a `RenderColors` `ThemeExtension` instead.
   3. _Move._ `git mv apps/android/lib/rendering packages/pirc_render/lib/src`; the
      library `package:pirc_render/pirc_render.dart` exports the chat surface (Markdown,
      code, math, Mermaid, static HTML and forms). Imports in `lib/`, `test/`,
      `integration_test/` and `tool/` are rewritten in the same commit. The d3-sankey
      licence asset that `licenses.dart` registers moves with the code and is read as
      `packages/pirc_render/assets/…`. Renderer tests that import no `live/` code move to
      `packages/pirc_render/test`.
   4. _Tier 3 behind interfaces._ Canvas drawing and pointer input, the computed-style
      export and script form submission move into `packages/pirc_render_document`,
      which depends on `pirc_render` and plugs in through `RenderHost.documentRuntime`
      (null for chat: a `<canvas>` stays blank, script submissions are refused). The
      computed-style spec type, the canvas sizing layout and the canvas limits stay in
      `pirc_render`. The dialog top-layer layout and the script callbacks remain in
      `native_html.dart`: they are inline, attribute-driven layout paths without
      imports of their own, and are split when M8 rebuilds the document code. The `live/document_*`
      files and their Kotlin counterparts stay in `apps/android`: they depend on the
      old Gateway client and are rebuilt on `pirc_client` in M8. A default-suite test
      walks the transitive imports of `package:pirc_render/pirc_render.dart` and fails
      if a tier-3 file is reachable.
   5. _Web compile._ Replace `dart:io` in `native_raster_images.dart` with a
      conditional import, and the 64-bit `ByteData` accessors in
      `mermaid/mindmap_cose.dart` with two 32-bit reads, and the integer literal in
      `html_input_sizing.dart` that JavaScript cannot represent. Pin
      `flutter_math_fork` to an exact version, with a comment that 42 imports use its
      internals. A throwaway `flutter build web` of `NativeMarkdown` compiles.
      Renderer tests that read Chromium captures still read them from
      `apps/android/tool/parity/fixtures/`; M8 moves those fixtures.
      Done when: `pirc_render` analyzes with no `apps/android` import; the import-graph
      test passes; the moved fast tests pass; `apps/android` analyzes.
3. **Client package** (`pirc_client`, pure Dart; inside the Flutter workspace its
   tests run with `flutter test`, because `dart test` refuses to resolve there).
   - API models for the capability document, session snapshot, events, command
     results and errors, written against the Gateway routes on `main` (M2.1–M2.4),
     not against the old clients.
   - Timeline reducer ported from `core/timeline/{Timeline,Events,PiMessages}.kt`,
     with the fixture harness from `TimelineFixturesTest.kt`; every file in
     `fixtures/timeline/` must match its `expected` projection.
   - `Transport` interface with an `io` adapter (`dart:io` `HttpClient` with redirects
     off, `Authorization: Bearer`, `dart:io` `WebSocket` with headers) and a `web`
     adapter (`BrowserClient` with credentials, browser `WebSocket`), chosen by
     conditional import. Every request sends `X-Pirc-Client: pirc-app/<apiVersion>`;
     every non-GET sends `X-Pirc-Request: 1`; 426 maps to `ClientUpgradeRequired`,
     401 to `PairingRequired`. The token store is an injected interface.
   - Event stream: cursor resume, backoff `min(20 s, 750 ms·2^n)` with jitter, early
     retry when connectivity returns or the page becomes visible, fatal close codes
     4400/4401/4403/4404.
   - Commands carry a client-generated command ID and `expectedBinding`; a request
     whose outcome is unknown (timeout, dropped connection after send) is marked
     uncertain and never re-sent through another path (N8). First-send is the only
     creation path. `GET /api/capabilities` is read on connect.
   - As built: `ApiClient.connect()` reads the capability document and refuses
     another `apiVersion`. An event connect times out after 15 s, and `retryNow`
     replaces a connect still in flight. On Web a refused upgrade (401/426) cannot
     be told from a dropped connection, so it is retried; a 4401 close stays fatal.
     The io adapter does the WebSocket handshake itself so redirects are never
     followed.
     Done when: fixture, transport (fake server), reconnect and command tests pass
     with `dart test`; the web adapter compiles (`dart analyze` and a
     `dart compile js` of a small entry point).
4. **State and app shell** (`pirc_ui`, `apps/app`).
   - `pirc_ui`: `tool/generate_tokens.dart` turns `docs/design/tokens.json` into
     `lib/src/tokens.g.dart`; a default-suite test fails when the generated file is
     stale. `PircTheme` builds light and dark `ThemeData` with token
     `ThemeExtension`s. `AdaptiveScaffold` picks one of the four layouts by width
     (≥ 1200, 900–1199, 600–899, < 600) with the rail, list, content and right-pane
     sizes from [client.md](client.md#design-system-and-layouts).
   - `apps/app`: Riverpod (`flutter_riverpod`, no code generation), `go_router` with
     the four tabs (Chat, Work, Activity, Calendar) and Settings as placeholders, en
     and zh-TW catalogs (ARB and `flutter gen-l10n`), a language setting, and the
     `PIRC_TAILSCALE`/flavor check.
   - As built: each tab is one route page whose open item is the `open` query
     parameter, so opening an item never rebuilds the list; the scaffold keeps
     list, content and side pane under stable keys, so a resize moves them and keeps
     drafts and scroll positions. The Traditional Chinese catalog is `app_zh.arb`
     (gen-l10n needs a base `zh` file); the app lists `zh_TW` as a supported locale on top
     of it, so Flutter's own strings are Traditional too. The app adds
     the renderer's `RenderColors` from the tokens, mapping the five names the
     tokens call differently (`web.bg`, `web.line`, `web.muted`, `code.head`,
     `border.default`). Language and appearance are not stored yet (M6).
     Done when: widget tests show each layout at 375, 700, 1000 and 1300 wide, and
     switching layout keeps the selected tab and route; light and dark build.
5. **Test layout and CI.**
   - `dart_test.yaml` in each package declares the tags `tier3`, `node`, `fonts`
     and `device`; the default run skips all four and reports them as skipped.
     They run with `flutter test --run-skipped -t <tag>` (a config `exclude_tags`
     cannot be lifted from the command line). Renderer tests that load host fonts
     are tagged `fonts`; the `pirc_render_document` tests are tagged `tier3`, except
     the Canvas decoder's work-budget tests, which are resource-safety regressions.
     The renderer suite had never run on Linux; tests that fail there for font
     reasons get the `fonts` tag when the Client workflow shows them.
   - Safety regressions (credential attachment and redirects, opaque origins,
     remote-content gating, content containment, request shapes) are untagged.
   - New workflow `.github/workflows/client.yml`: `flutter analyze` and the default
     tests for the workspace members, and both debug APKs and the Web build of
     `apps/app`. `android.yml` adds `packages/**` and `pubspec.*` to its paths and
     keeps building the old app.
     Done when: the default suites pass locally and the workflow file is valid.

---

## M6 Work and settings screens

Specification: [client.md](client.md) and the design handoff
([E](../docs/design/design-spec-pots.md), [D](../docs/design/design-spec-D.md),
[C](../docs/design/design-spec-C.md), [components](../docs/design/components.md),
[rules](../docs/design/design-rules.md)). Route formats are in
[gateway-and-node.md](../docs/development/gateway-and-node.md). The work touches
`apps/app`, `packages/pirc_client` and `packages/pirc_ui`; it changes no backend
code. Steps 1–7 run in order. Steps 8–15 can run in parallel after step 6.

Code goes in these places. API calls for one route family go in one file under
`packages/pirc_client/lib/src/api/` (new). Widgets that more than one screen uses go
in `packages/pirc_ui/lib/src/components/` (new), with the names from
[components.md](../docs/design/components.md). Screens and their Riverpod providers
go in `apps/app/lib/src/<area>/`. Every new string is added to `app_en.arb` and
`app_zh.arb` in the same commit. Client tests use `FakeTransport` from
`packages/pirc_client/test/support/fakes.dart`.

The old clients are the reference for behavior that the design does not describe:
`apps/android/lib/live/` and `apps/web/src/lib/`. They are read, not ported file by
file ([client.md](client.md#state)).

**Defaults the owner accepted on 2026-11-25.** The design leaves these points open
or gives two answers.

- **A. Token storage.** `flutter_secure_storage` holds the device token on Android
  and macOS until M8 adds the Keystore channel. Web has no token.
- **B. Updates of the Work list.** Lists read again on the hints of the
  `/api/hints` WebSocket, which needs no session (step 2).
- **C. Panels, artifacts and the task sheet at 900 and wider.** They use rule C: the
  right pane at 1200 and wider; they replace the middle at 900–1199; they are a full
  page below 900. The right pane holds one kind of content at a time.
- **D. Stop.** The composer has a secondary button "Stop this work", as in E36. The
  main button is always Send.
- **E. Tasks.** The backend has no task model yet
  ([contracts](../docs/architecture/contracts.md#open-acceptance-gaps)). M6 shows the
  goal, todo list and queue that the snapshot already holds. The D "send to" choice
  (D8) and the task detail sheet (D9) are not built.
- **F. Context and checkpoints panels.** Both are built as simple read-only pages,
  reached from a "More" entry after the six panel tabs. This answers the carried-over
  Context inspector item.
- **G. Entry to a project.** A tap on a project group header in the Work tab opens
  the project page.
- **H. Management approval screen.** M6 builds the screen. M11 only makes the Web
  build the served one.

The design uses 接管 for "take over a work session". 接手 means the receiver of a pot
handover, which is M7.

1. **Fill the gaps in `pirc_client`.**
   - `Session` gains `origin` (kind `schedule`) and `writeLease`. The `delegation`
     kind is not mapped: M4 step 10b removes delegations. `Capabilities` gains a
     `pots` getter.
   - `HintMessage.types` gains `pots_changed`, `threads_changed`,
     `approvals_changed`, `activity_changed` and `budget_requests_changed`. Today
     these frames are dropped.
   - `pi_messages.dart` maps `customType: "pot-instruction"` to a message with the
     pot's name and ID from `details` (`potName`, `potId`, `workId`,
     `instructionId`). The old `pots-dispatch` case is deleted.
   - `policy.dart` `errorFor` maps `409 environment_required` and `409 taken_over`
     to typed errors.
   - `ApiClient` gains `patch`, `put` and `delete` helpers. `TransportConfig` gains
     an optional callback that returns the management grant; the transport sends it
     as `x-pirc-management` only to `/api/devices*`, `/api/providers*` and
     `/api/provider-auth/*`.
     Done when: unit tests cover each item, and a safety test shows that the grant
     header is never sent to another path.
     Deletes: the `pots-dispatch` mapping.
2. **Storage, pairing and connection** (`apps/app/lib/src/connection/`).
   - Add `shared_preferences` (language, appearance, text size, start tab, Gateway
     URL) and `flutter_secure_storage` (device token, default A). The app's
     `TokenStore` reads the secure store. Check the macOS sandbox build first: M5
     added no Keychain entitlement.
   - Pairing uses the current v1 flow: the user pastes a
     `pirc://pair?url=<origin>&token=<token>` link. The page shows "checking",
     "not valid" and "paired". It calls `ApiClient.connect()` before it saves the
     token. The QR scanner and the `pirc` URL scheme come in M8. The Web build has no
     pairing page.
   - Providers: `connectionProvider` (the transport, `ApiClient`, capabilities and
     account) and `connectionStateProvider`. `PairingRequired` (401 or close code
     4401 on the event socket) clears the token and opens the pairing page.
     `ClientUpgradeRequired` shows a blocking "update the app" page.
   - Hints (default B): `pirc_client` gains a `HintStream` for the `/api/hints`
     WebSocket, with the reconnect rules of `SessionEventStream`. The Gateway replays
     nothing, so each list reads again after every connect and reconnect. Close code
     1013 means that the client was too slow; the stream connects again.
   - Shared state widgets: the offline banner ("Offline. What you see may be out of
     date."), "Reconnecting…" and the reconnect overlay that shows no buttons until
     the state is known (C § states, `StatesD`).
     Done when: tests cover pairing (valid, wrong link, 401, 426), token removal on
     4401, saved language and appearance after a restart, and `HintStream` (a hint
     arrives, a reconnect asks for a new read, close code 1013).
3. **Drawer and shell (E21).** The ☰ button opens a drawer over the stationary page
   (widths 310, 396 and 412). It shows the connection state, one row for each host
   from `GET /api/nodes`, the Settings entry and the light/dark switch. The user row
   shows the account name only; usage is M7. Tab badges are yellow.
   Done when: widget tests at 375, 700, 1000 and 1300 wide show the drawer open and
   closed, and the drawer keeps the selected tab.
4. **Work tab (E2–E4).**
   - Data: `GET /api/sessions`, `GET /api/workspaces`, `GET /api/pot-works` and
     `GET /api/model-approvals?state=pending`, loaded again on `sessions_changed`,
     `pots_changed` and `approvals_changed` hints from `HintStream`. A session is
     "opened by a pot" when a pot work has its `sessionId`; the session itself has
     no pot field.
   - Filters: All; Needs you (`runStatus` is `waiting_input`, plus pending model
     approvals); Running (`runStatus` is `running`); Mine (no pot work and no
     `origin`); Opened by pots. Each filter shows its note from `PhoneE`.
   - Rows have no avatar. Line 1: name, "From <pot>" or the schedule title, and the
     time. Line 2: host and state, with a symbol and text. Sessions are grouped by
     workspace under a header with a folder icon, the name and the count; the search
     field filters names and project names on the device.
   - Row actions: rename, pin, settle (`PATCH /api/sessions/:id`), delete
     (`DELETE`), and mark read (`POST /api/sessions/:id/read`) when a session opens.
   - A model approval row is shown but does not open; the approval sheet (E25) is
     M7.
     Done when: tests cover each filter, the grouping, each hint and each row
     action; golden images at the four widths, light and dark.
5. **Work conversation, reading.**
   - A `SessionController` for one open session (under 500 lines): snapshot,
     `SessionEventStream`, `reduceEvent`, a new snapshot on `SnapshotNeeded`, and
     the control lease with `LeaseHeartbeat` tied to app visibility.
   - Top bar: back (not at 1200 and wider), the name, the environment line (state
     dot, project, host) and the panel button.
   - Timeline: a reversed `ListView`. User and assistant messages use
     `NativeMarkdown` in document style, without bubbles. Tool calls are grouped in a
     `RunCard` ("n tool steps", failures marked with ✕ and text). System notices use
     `SystemEvent`.
   - Scrolling follows new output only when the view is at the bottom; otherwise a
     "New content ↓" or "A question waits for you ↓" button shows.
   - Control: when another client holds the lease, the composer is read-only and
     shows "Controlled by <name>" with "Take control" (`acquire` with `force`).
     Done when: tests replay `fixtures/timeline/` into the screen, cover reset and
     reconnect, and cover lease loss and take control.
6. **Composer, first-send and the model sheet.**
   - Composer (`ComposerDock`): attachment button, model button, steer or queue
     choice (`steer`, `follow_up`), Send, and "Stop this work" while a run is active
     (default D). `stop` returns the cleared queue text to the draft. Drafts are kept
     per session in app storage and are never sent automatically.
   - Commands go through `CommandSender` with `session.binding`. On
     `stale_environment` the draft stays and the screen loads a new snapshot. An
     uncertain command shows "Not sure it arrived" with "Check status"
     (`CommandSender.resolve`); it is never sent again (N8).
   - New conversation (D2, D3): the "new" button opens a draft with a workspace
     sheet that lists hosts and workspaces. A host that is offline shows the reason
     and cannot be picked. The first Send runs `FirstSendClient.send`. The draft is
     not in the Work list until it is accepted. States: "sending", "not sure it
     arrived" with "Check status" (`receipt`), and "refused" with "Send again" as a
     separate action (`retry`). A first-send journal in app storage lets the app
     check an open operation after a restart.
   - Attachments: `POST /api/sessions/:id/uploads`, or the first-send attachment
     route for a new conversation. The file pickers are native and come in M8; M6
     uses the Flutter `file_selector` plugin.
   - Model sheet (C option 3): two rows, "Model" and "Thinking", each with a
     sub-list. Data from `GET /api/models`. Changes are the `set_model` and
     `set_thinking` commands. A model without thinking disables the row. The goal,
     todo list and queue show above the composer (default E).
     Done when: tests cover each command, the stale binding, the uncertain state,
     every first-send state and a restart with an open operation.
7. **Questions and approvals.** `QuestionCard` for the four interaction kinds
   (`select`, `confirm`, `input`, `editor`), answered with
   `POST /api/sessions/:id/interactions/:interactionId/answer`. States: waiting,
   sending, answered (one summary line), expired (no buttons), and "control is on
   another device" (Send disabled, with "Take control"). An answer from another
   device turns the card into "handled elsewhere". The approval mode control sends
   `set_approval_mode`. A `relay.*` interaction needs no lease.
   Done when: tests cover each kind and each state, and two clients that answer the
   same question.
8. **The From line and take over (E36).**
   - A `pot-instruction` message shows a "From <pot>" tag above the instruction and
     a source line under it ("Not sent by you"). The name comes from the message
     `details`, never from the text.
   - While the pot work's `state` is `open`, a dark bar says that the pot
     coordinates the work, with a 接管 button. The composer then accepts only
     answers to questions and Stop; its hint says "Take over to send messages". The
     Gateway does not refuse a user command before a take-over, so the app applies
     this rule.
   - 接管 calls `POST /api/pot-works/:id/take-over` with the work ID, not the
     session ID. After success a plain banner says that the pot sends no more
     instructions here. `409 taken_over` from a second device is treated as success.
     Back returns to the screen the user came from.
     Done when: tests cover both states, the composer rule, the 409 case and a
     `pots_changed` hint that arrives from another device.
9. **Artifacts.** `pirc-artifact` result blocks in a message become a `ResultCard`
   (kind, version, state, title, summary; copy, share, open). `ResultReader` opens
   in the place default C gives. A newer version shows a note with a "Switch to vN"
   button; the reader never switches by itself, and each version keeps its own
   reading position (P1, 3A). States: generating, done, newer version, failed (the
   last good version stays), not supported (Markdown text). There is no artifact
   route; the data comes from the timeline. Reference: `live/artifacts.dart`.
   Done when: tests cover each state, the manual switch and the kept positions.
10. **Work panels.** One container with `PanelTabs` (Files, Git, Terminal, Tasks,
    Browser, then "More" for Context and Checkpoints). It loads a panel when it
    opens and again when a `panel_changed` event names its section. The agent names
    only `context`, `background` and `team`, so Files, Git and Terminal read again on
    every `panel_changed` and when a run settles. The Memory panel is removed: the
    session memory it showed is gone from the backend, and workspace memory has no
    client route.
    - 10a. _Files and Git_ (read only): `GET /api/sessions/:id/files[/content]` with
      a path bar; `git/status`, `git/diff`, `git/log` and `git/commits/:sha` with a
      diff view.
    - 10b. _Terminal_: the list (`GET|POST …/terminals`, `…/close`) and the
      full-screen terminal on the stream WebSocket with `xterm`, always dark, with
      the extra key row. Create, type, resize and close need the control lease;
      without it the screen is read-only.
    - 10c. _Tasks_: `GET …/panel/state` (background tasks, teammates),
      `…/panel/background/:taskId` and its `stop`.
    - 10d. _Browser_: the `…/browser/stream` WebSocket, take and return control, and
      `…/browser/recording`: the recordings named by the browser log load with
      that route and open in another app through the share sheet (WebM does not
      play in the app on every platform).
    - 10e. _Context and Checkpoints_ (default F): `GET …/panel/context`; the
      checkpoint list, preview, recovery job and "continue" routes under
      `…/checkpoints`. Recovery is a user action and needs the control lease.
      Done when: each panel has tests for loading, empty, offline, failed and
      read-only, and the container has tests at the four widths.
11. **Environment switching (D10–D13).** Shown only when
    `features.environmentSwitching` is usable.
    - The workspace sheet opens from the environment line: host, folders with their
      rights (`GET …/environment`, `GET|POST …/grants`, `…/grants/:id/revoke`) and
      the current state.
    - "Switch host…" creates a preview (`POST …/environment-transitions/previews`
      with `targetWorkspaceId` and `expectedBinding`) and shows what stops, what
      stays and what the target lacks. Cancel changes nothing. Confirm, acknowledge,
      cancel and reauthorize use the routes of
      [contracts § 7](../docs/architecture/contracts.md#7-transition-read-model-and-recovery).
    - While a transition is active a banner shows its steps, and the composer keeps
      the draft and sends nothing. When the source host is offline the banner says
      that nothing starts on the target before the source confirms.
      Done when: tests cover preview, confirm, `plan_changed`, applying, the offline
      source and a second device that reads the result.
12. **Projects (D4–D6, D19).** Opened from a group header (default G).
    - M4 step 10b removed the assistant-only chat projects and the project links.
      The backend no longer has project files, rule instructions
      (`…/instructions`) or the delete preview (`GET|POST …/deletion`), so none of
      them is built.
    - Tabs: Conversations (the Work rows of that workspace; Back from a
      conversation opened here returns to the project page), Resources (the
      workspace capabilities, `GET|PATCH …/capabilities`) and Rules (the project
      config, `GET …/project-config`, and its trust, `POST …/project-trust`),
      shown only when the workspace's mode has `project_config`.
    - "New project" uses `POST /api/workspaces` (a folder on a connected host).
      "Remove project…" asks once and calls `DELETE /api/workspaces/:id`; an
      offline host refuses it with `node_offline`, and the app offers to try again.
    - Not built: Notes and Board (marked as planned in D), and leaving a project
      (D17, D18), which has no route.
      Done when: tests cover each tab, creation, removal and a removal refused by an
      offline host.
13. **Calendar (D21–D30).**
    - Month, week, day and list views over `GET /api/calendar`; the time zone under
      the title; marks by shape (dot, bar, square, yellow square for missed).
      Tap the date heading to choose a year and month with two wheels. The month
      wheel wraps in both directions without moving the year. Confirm to jump.
      Arrows step by the current view. Dragging the month grid up or down moves it
      by weeks, without end, and the title names the month most days belong to
      (P101; a horizontal swipe belongs to the tabs).
      An empty week shows one message instead of seven empty date headings.
    - Personal events: `POST|PATCH|DELETE /api/calendar/events`, with the repeat
      scope sheet (this one, this and later, the series). A drag opens a draft; only
      Save changes the event.
    - Agent tasks: `/api/schedules` (create, edit, delete, run,
      `runs/:runId/dismiss`). A missed run is never run again without a choice. A
      task whose target is gone is shown as paused, and Save stays disabled until a
      new target is picked.
    - Agent access: `GET|PATCH /api/calendar/permissions`. A change proposal in a
      conversation is a `QuestionCard` with the before and after values.
      Done when: tests cover the four views, each event form, the three repeat
      scopes, a missed run and a paused task.
14. **Settings (E22).** Opened from the drawer; content is at most 720 wide.
    - Pages: account and this device; model providers and the default model
      (`/api/providers*`, `/api/provider-auth/*`; a paired app needs the `providers`
      grant from step 15); memory (`/api/memory*`); notifications; calendar and
      agent access; general (language, appearance, text size, time zone, start tab;
      the time zone is this device's or a fixed UTC offset, kept on the device, and
      the calendar reads, shows and creates in it);
      modes (read only, `GET /api/modes`); about (app and Gateway versions,
      licences).
    - Notifications show what `GET /api/push` reports, the push targets with
      Remove, and "Send test". The three levels of D20 and the quiet hours need a
      Gateway setting that does not exist; they move to M8 with push.
    - "Unpair this device…" removes the token and local data after a confirmation.
    - A row is shown only when it does something. The pots row and the usage row
      are M7.
      Done when: each page has tests for loading, failed and the main action.
15. **Devices and the management approval screen.**
    - App side (`native_management_access.dart` is the reference): create a request
      with a SHA-256 challenge and a capability list, show the address to open in a
      browser, poll the request, claim it with the verifier, and keep the grant in
      memory only. The grant is dropped when it expires, when the user unpairs and
      when the app stops.
    - Devices page: list (`devices:read`), revoke (`devices:revoke`) and "Pair a new
      device" (`devices:pair`), which shows the link and its QR code one time, with
      the lifetime of the new device.
    - Approval screen (default H): the route `/?nativeManagement=<id>` in the Web
      build. It shows the device name, each capability with its own text, the pairing
      lifetime for `devices:pair`, and Approve and Deny. The Gateway accepts these
      two calls only from a browser identity, so the route does not exist in the
      Android and macOS builds.
      Done when: tests cover the whole grant flow, expiry, denial, each device
      action without its grant, and the approval screen for every capability.
16. **Close the milestone.** Golden images of every M6 screen at phone, tablet
    portrait, tablet landscape and desktop widths, light and dark, compared with
    `docs/design/screenshots/`. A test checks that `app_en.arb` and `app_zh.arb`
    have the same keys. The placeholder classes in `tab_screen.dart` for Work,
    Calendar and Settings are deleted. Update the status table.

## M7 Pots screens

Specification: the design handoff for E ([spec](../docs/design/design-spec-pots.md),
screens E1–E36, prototype `docs/design/prototype/PhoneE.dc.html?start=<name>`,
screenshots `docs/design/screenshots/E-*`), [pots.md](pots.md) for behaviour, and
[components](../docs/design/components.md) and [rules](../docs/design/design-rules.md).
Every route, field and event is in
[gateway-and-node.md](../docs/development/gateway-and-node.md). The conventions of M6
hold: one API file per route family in `packages/pirc_client/lib/src/api/`, shared
widgets in `packages/pirc_ui/lib/src/components/` under the names of components.md
and section 10 of the E spec, screens and providers in `apps/app/lib/src/<area>/`,
every new string in `app_en.arb` and `app_zh.arb` in the same commit, client tests on
`FakeTransport`, app tests on `test/support/harness.dart`. Step 0 is backend work
done before step 3 starts; steps 1–2 run first, then 3–13 in any order, then 14.

**Fidelity.** The phone layout (below 600 wide) must look exactly like the design:
the same sizes, spacing, type, colours, radii and icons as the E prototype and its
CSS (`pirc-c.css` → `pirc-d.css` → `pirc-e.css`) and `docs/design/tokens.json`. Each
phone screen is accepted by putting its golden image next to its screenshot in
`docs/design/screenshots/E-*` (light and dark); every visible difference is listed in
the step's commit and fixed, or the design is shown to be wrong and the owner is
asked. Tablet and desktop follow the layout rules of E spec § 9 with the same
components.

**Settled for M7 (no open choices).**

- **Avatars**: a pot, a group and the user each have a colour (`avatarColor` 1–5)
  and may have an uploaded picture (`avatarImage`), kept by the Gateway so every
  device shows it. The app crops the picked image to a square and scales it to
  512 × 512 (PNG or WebP) before uploading; the colour stays as the fallback while
  the picture loads or when it is removed.
- **Personality templates** (E7) fill the personality field with this text; the user
  can edit it. Rigorous: "Precise and careful. Checks facts before answering, says
  when unsure, and prefers correctness over speed." Concise: "Brief and direct.
  Answers in as few words as possible and skips pleasantries." Friendly: "Warm and
  encouraging. Explains things plainly and checks that the user is comfortable with
  the next step." Custom: an empty field. zh-TW: 嚴謹「精確細心，回答前先查證，不確定時直說，寧可正確也不求快。」、簡潔「簡短直接，用最少的字回答，不寒暄。」、友善「溫暖、鼓勵人，用平常的話說明，確認你對下一步沒有疑問。」
- **Speech preview** (E7) shows one fixed sample line per template (en/zh in the ARB
  files); no model is called.
- **Thinking levels** follow the selected model: the picker lists only the levels
  `GET /api/models` gives for that model (`thinkingLevels`), labelled Minimal 最低
  (`minimal`), Low 低 (`low`), Medium 中 (`medium`), High 高 (`high`), Extra high
  超高 (`xhigh`), Max 最高 (`max`); a model without thinking shows the row disabled.
  When the model changes and its list lacks the chosen level, the nearest lower
  level is chosen. "Adjust by itself" is `thinkingAuto`.
- **Budgets** (E9): money per month in US dollars (sent as micro-dollars) and tokens
  per day. A new pot starts with US$20 per month and 5,000,000 tokens per day (2,000,000
  until 2026-12-30). Either
  limit can be switched off, not both: the step shows two switches and the last one
  on cannot be turned off. Subscription usage counts in money only when "show
  API-equivalent price" is on (P20), so the token limit is the one that always
  applies; the help text says so. When either limit is used up, the user gets a
  notification and the pot's direct thread a notice; at 80 % of either, the pot is
  told at the start of its next run (no extra wake). Owner-wide caps in Settings →
  pots: 0 means no owner-wide cap.
- **Defaults of a new pot**: reach "only answer"; observe nothing; DM send and
  receive "all"; no work locations; 2 concurrent works; autonomy review off while
  reach is "only answer", every 2 days for the other reaches (P61; the default follows
  the reach until the user picks an interval, and step ③ can change it either way); main model = the Gateway's default model
  (`GET /api/models` `defaultModel`), thinking Medium, no fallbacks, no work models.
- **"Waiting on you"** for a pot is `needsYou` from `GET /api/pots` (pending model
  approvals, open budget requests, handovers it proposed, suspended causal roots it
  started). Its chat row shows the yellow `status.warningSoft` badge with that
  count; unread messages use the ink badge.
- **Avatar status** (E1 dots) comes from the pot's `status`: `working` → green
  three-dot capsule (no animation with reduced motion), `unavailable` → grey dot,
  `idle` → nothing.
- **Observation notifications** are shown at the top of the Activity tab as a
  "Noticed" section (open ones first, "Mark read" on each); the Activity tab badge
  counts open notifications. A push opens the Activity tab on that notification.
- **Activity type labels** (E5 tags): `dm` 私訊 / Message, `group_message` 群組 /
  Group, `assign` 交辦 / Handed over, `work_opened` 開工 / Opened work,
  `work_instruction` 送出指示 / Instruction, `file_read` 讀取 / Read,
  `thinking_adjust` 自動調整 / Auto-adjusted, `fallback` 備援 / Fallback,
  `awaiting_confirm` 等你確認 / Needs your OK, `awaiting_approval` 等你核准 /
  Needs approval, `approval_answered` 已核准 / Approval answered,
  `forwarded_to_user` 轉給你 / To you, `budget_request` 申請額度 / Budget request,
  `budget_exhausted` 額度用完 / Out of budget, `loop_guard` 已暫停連鎖 / Chain
  paused, `handover_proposed` 提議交接 / Proposed handover, `review` 自主檢視 /
  Review, `reminder_set` 提醒 / Reminder, `autonomy_changed` 自主設定 / Autonomy,
  lifecycle kinds (`created` … `deleted`) 狀態 / Status.
- **"Adjust ○○'s permissions…"** in E16 opens that pot's settings (E24) scrolled to
  step ③; it never changes a permission by itself.
- **Pause sheet** (E13): "While paused" lists: no new messages or events are
  delivered (they wait), reviews and reminders wait, it starts no work. "Goes on":
  works it already opened keep running under their own controls, its threads stay
  readable, nothing is handed over. The confirm button calls pause.
- **Groups** may be edited by the user only: name, colour, host, members (2–16). A
  pot is never added to a group automatically.
- **The user's avatar** is not shown on the user's own bubbles in pot and group
  conversations (they are the right-hand bubbles); in a pot's point of view
  (E18–E20) the user's messages show the user's avatar.
- **Archived pots** are not in the Chat tab; Settings → pots lists them, and each
  opens its old conversations read-only, with Restore.

0. **Backend additions** (not client work; done before step 3).
   - Threads: a per-owner read position (`POST /api/threads/{id}/read` with
     `{ seq }`); `GET /api/threads` gains `unread` and `lastMessage` (author, first
     line, `createdAt`).
   - Pots: `GET /api/pots` and `GET /api/pots/{id}` gain `status`
     (`working`, `idle`, `unavailable`), `needsYou` and `budgetLeft`
     (`moneyMicros`, `tokens` left in the current windows).
   - Models: `GET /api/models` gains `defaultModel` (`provider`, `id`, `thinking`)
     and, per model, `thinkingLevels` (the levels it accepts, from `minimal`,
     `low`, `medium`, `high`, `xhigh`, `max`; empty without thinking). `max` becomes
     a level of its own wherever a thinking level is accepted (pots, schedules,
     sessions), sent to providers that have it.
   - Pictures: `POST /api/images` (PNG, JPEG or WebP, at most 1 MiB) returns an
     `imageId`; `GET /api/images/{id}` serves it to its owner with long caching.
     Pots (`profile.avatarImage`), groups (`avatarImage`) and the user
     (`avatarImage` in `/api/me`) refer to one; replacing or removing it deletes the
     old picture.
   - Budgets: a pot's money and token limits may each be `null` (off), both only
     by the user's confirmation (owner, 2026-12-23; [`pots.md`](pots.md));
     new pots default to US$20 a month and 5,000,000 tokens a day (2,000,000 until
     2026-12-30). At 80 % of either
     limit, `pot.context` adds a budget notice to the pot's next run; when either is
     used up, the user gets a push and the pot's direct thread a system notice, once
     per window.
   - The user: `GET|PATCH /api/me` (`displayName`, `avatarColor`); pots call the
     user by `displayName` (`pot.context`).
   - Groups: `PATCH /api/threads/{id}` (`name`, `avatarColor`, `hostPotId`,
     `memberPotIds`, with the thread's `revision`) and `DELETE /api/threads/{id}`
     (groups only).
   - Point of view: `GET /api/pots/{id}/view` adds `instructions` (what the pot sent
     into work sessions, newest first, with the work's title and session).
     Done when: Gateway tests for each, and the routes are in gateway-and-node.md.
1. **Client package.** `packages/pirc_client/lib/src/api/`:
   - `pots_api.dart` (extend): full `Pot` model (profile, work, permissions, models,
     autonomy, state, revision, status, needsYou, sessionId), create, read, patch by
     section with revision, pause/resume/restore, held items, memory read and forget,
     retire preview and retire, settings read and patch.
   - `threads_api.dart`: threads (list, direct thread of a pot, create group, patch,
     delete, read position), messages (page with `before`, post with `mentions` and
     `all`), the `Card` union (`model_approval`, `budget_request`, `work`, `handover`,
     `loop_guard`) and `authorName` for deleted pots.
   - `decisions_api.dart`: model approvals (list, read, answer), budget requests
     (list, read, answer), handovers (list, read, create, confirm with revision,
     reject), causal roots (read, resume, stop).
   - `activity_api.dart`: activity (filters `potId`, `kind`, `since`, `until`,
     cursor `before`), pot view, observation notifications (list, read).
   - `me_api.dart`: `GET|PATCH /api/me`; `usage_api.dart`: `GET /api/usage`.
   - `HintStream` kinds used by M7: `pots`, `threads`, `approvals`, `activity`,
     `budgetRequests`, `notifications`, `causalRoots`.
     Done when: a test per route (request shape and parsing, including each card
     kind and a deleted author).
2. **Shared components** (`pirc_ui`, names from E spec § 10): `Avatar` (sizes 28,
   36, 48, 88; colours `avatar.1`–`avatar.5`; `me`), `AvatarStatus`, `GroupAvatar`,
   `ChatRow` (with and without avatar), `Bubble` (pot conversations and point of view
   only; mine on the right, a pot's tinted 18% of its colour in point of view),
   `HandoffLine`, `WorkCard`, `MentionPopover`, `ProfileHeader`, `HandoverItem` (fit
   ok / narrowed / stop / muted), `ModelAccess` (direct / ask you), `LogRow` with
   `LogTag`, `PovBar`, `Stats` (cards, heatmap, weekly bars, cumulative area, bar
   list).
   Done when: widget tests and golden images of each at phone width, light and
   dark.
3. **Chat tab (E1) and New (E6).** The list holds every non-archived pot's direct
   thread and every group, newest `updatedAt` first; a row shows the avatar with its
   status, name, `intro`, time, the last message's first line and the badges of
   the settled list above. Archived pots are not listed here. Read again on
   `pots_changed` and `threads_changed`. The ＋ button opens E6 with "New pot" and
   "New group" (the latter disabled with a note until two pots exist). Empty state:
   one line and a "New pot" button. The 32-pot limit shows the backend's message.
   Done when: tests for ordering, both badges, the status dots, the empty state and
   each hint; goldens at the four widths, light and dark.
4. **New pot (E7–E10).** Four steps with Back / Next; the last says "Create".
   ① avatar colour or picture (pick, crop, upload), name (1–40), personality with the templates. ② intro (≤ 200),
   work description (≤ 8000), responsibilities (add, edit, reorder, remove; title
   ≤ 200, optional detail). ③ reach (only answer / observe and suggest / start
   work); observe scopes, one switch each (calendar, schedules, and pickers for
   workspaces, projects and sessions from `GET /api/workspaces` and
   `GET /api/sessions`); DM send and receive, each all / selected / off, with a pot
   picker for selected; when reach is "start work": work locations (workspace and
   read/write), max concurrent works (0–16), budgets (two limits with their switches, per the settled rule); autonomy review interval
   (off, 1 day, 2 days, 1 week; the default is off for "only answer", 2 days otherwise, P61). ④ main model and fallbacks from `GET /api/models`, thinking (the model's levels), "adjust by itself", and when reach is "start work" the work models,
   each direct or ask; otherwise the explanation text instead. "Create" posts the
   whole input once and opens the new pot's conversation. A backend 400 shows its
   message on the step it concerns; nothing is lost on Back.
   Done when: tests for each step's validation, the reach-dependent sections, a full
   create request, and the error path; goldens of the four steps.
5. **Pot conversation (E11).** The pot's direct thread: bubbles (mine right, the
   pot's left with its avatar), system messages as notices, cards by `card.kind`:
   - `work` → `WorkCard` (title, state from `GET /api/pot-works/{id}`; opens the
     work conversation of M6);
   - `model_approval` → a card that opens the approval sheet of step 6;
   - `budget_request` → a card with Approve / Approve another amount / Deny;
   - `handover` → a card that opens the handover of step 8;
   - `loop_guard` → a card with Resume / Stop the chain / Pause the pots involved.
     Each card reads its item and shows its current state; a decided card shows the
     decision in one line. The composer posts `{ body }`; the pot's reply arrives as
     a message (`threads_changed`). The read position is sent when the newest message
     is shown. Older messages load on scroll (`before`). The header shows the avatar,
     name, status and opens the profile (E12). A deleted pot's thread is read-only and
     uses `authorName`.
     Done when: tests for each card and its states, paging, the read position, a
     deleted pot's thread and the hint updates; goldens.
6. **Model approval sheet (E25–E26)** from a card, the Work tab's "Needs you" row
   (M6 left it closed; it opens the sheet now) or a push. It shows the work title,
   model and thinking, the pot's reason, estimated cost and remaining budget, with
   Deny, Deny with a reason (expands a field, ≤ 2000) and Allow once. A second
   device's decision shows "Answered" with the result. Budget requests use the same
   sheet layout with Approve / Approve another amount (a field in the request's
   unit) / Deny.
   Done when: tests for each answer, the reason, the 409 of an answered item and the
   three entry points.
7. **Pot profile, settings, pause and memory (E12, E13, E24).** Profile: header
   (avatar 88, name, intro, status), Message / Settings / Pause or Resume actions,
   responsibilities, what it may do (a plain summary of permissions), its recent
   activity (five rows, "See all" opens Activity filtered to it) and its memory
   (notes from `GET /api/pots/{id}/memory`, each with Forget). Settings (E24) is the
   four steps on one page, each section saved on its own with the pot's revision
   (a 409 reloads and keeps the edit visible), then Pause, Hand over…, Archive or
   delete…. The pause sheet follows the settled text.
   Done when: tests for each section's save and conflict, pause and resume, forget a
   note; goldens.
8. **Handover and retire (E14–E17).** Handover: pick the receiver (another pot or
   you), tick items from `GET /api/pots/{id}/held`, create, then show each item's
   fit and reason and Confirm (with the revision) or Cancel. A pot's proposal (its
   card) opens the same screen with the banner and only Confirm / Reject. Retire:
   segmented Archive / Delete, a target per item (another pot, you, none) and "Give
   everything to…", the preview (`…/retire/preview`) with "Will stop" and "Kept", and
   the button "Hand over and archive" / "Hand over and delete". Delete asks once more
   with the pot's name typed. After delete the pot's conversation becomes read-only
   and the app returns to the Chat tab.
   Done when: tests for each fit, a pot's proposal, rule-1 refusal text, the preview,
   archive and delete; goldens.
9. **Groups (E32–E35).** New group: name, colour or picture, host, members (2–16 pots). The
   group conversation: bubbles with each pot's avatar and name; the composer's @
   opens `MentionPopover` (members with their reach and `budgetLeft`) and "@all" with
   the warning that every member will be woken; the request sends `mentions` (pot
   IDs) and `all`. Group info: members, host, edit (`PATCH`), delete.
   Done when: tests for creation, mention and all requests, editing with revision,
   deleting; goldens.
10. **Activity and point of view (E5, E18–E20, E27).** Activity: the "Noticed"
    section, then rows (`LogRow`) newest first with paging, filters by pot and by
    kind; filtering to one pot shows "See ○○'s point of view". Point of view: the
    read-only bar, the pot's threads (its direct thread, groups, pot DMs) and the
    messages it sent, the instructions it sent into work (E19, opening the work
    conversation), and pot DMs (E20) as read-only threads. A row opens its reference:
    thread, work session, approval, handover.
    Done when: tests for paging, both filters, each reference, the notifications
    section and point of view; goldens.
11. **Settings → pots (E23).** Totals at the top (this month's money and today's
    tokens from `GET /api/usage`, actor `pot`), owner caps (money per month, tokens
    per day), when exhausted (pause all / ask), activity retention (1–3650 days),
    then the pots and the archived pots (open the old conversations read-only, Restore). Saved with the settings revision.
    Done when: tests for each field and restore.
12. **You and usage (E28–E31) and the drawer user row.** `GET /api/usage` over the
    shown range: the six numbers, the heatmap (18 / 26–30 / 40 weeks by width), 12
    weekly bars, the cumulative area, this month by pot and by model as bar lists.
    Subscription money shows only when "show API-equivalent" is on (P20), marked as
    an estimate. Edit profile sheet: display name, colour and picture (`PATCH /api/me`, `POST /api/images`). The
    drawer's user row shows the display name and opens this page.
    Done when: tests for the numbers, the ranges by width, the estimate marking and the profile edit (name, colour, picture upload and removal); goldens.
13. **Work tab additions (E2–E4, E36).** "Opened by pots" rows open the work with the
    pot bar of M6; a pending model approval row opens the sheet of step 6; the
    conversation of a pot-opened work shows its `WorkCard` header link back to the
    pot.
    Done when: tests for both entry points.
14. **Close the milestone.** Goldens of every E screen at the four widths, light and dark; the phone ones compared with `docs/design/screenshots/E-*` per the fidelity rule, with no difference left unexplained; the ARB key test passes;
    the placeholder for the Chat and Activity tabs is deleted; the status table is
    updated.

## M8 Android cutover

Goal: the new app (`apps/app`, application ID `org.mozufu.pirc`) does everything the
old app (`apps/android`, `dev.pirc.mobile.preview`) does on Android, and the old app
is deleted. The two IDs differ (M5 step 1), so the new app installs beside the old one
and cannot read its token: a user pairs again and then uninstalls "pirc preview" (P5).

Specification: [client.md](client.md#transport) for what stays in Kotlin and the
background client; design C § 6 (`docs/design/design-spec-C.md`, screenshots
`docs/design/screenshots/C-手機/8, 9, 11, 13–15, 28, 30` and `C-通知/`) for
notifications and the quick-reply overlay; design D § 11 (D20) for notification
levels; [device tokens](../docs/development/gateway-and-node.md#device-tokens) for
the current pairing. The old app is the reference for behavior, not for code: read
`apps/android/android/app/src/main/kotlin/dev/pirc/{android,pirc_mobile}/` and
`apps/android/lib/live/`, and port a file only when it already has no old Gateway
client in it (for example the ML Kit scanner flow or the canvas font loader).

Conventions. Kotlin lives in `apps/app/android/app/src/main/kotlin/org/mozufu/pirc/`,
one package per feature. Each feature has its own method channel named
`org.mozufu.pirc/<feature>` (`credentials`, `push`, `notifications`, `overlay`, `scanner`,
`files`, `media`, `images`, `fonts`, `scripts`), with a Dart wrapper in
`apps/app/lib/src/platform/` (or in `pirc_render_document` for the document channels)
and a fake for tests. Kotlin unit tests run with `./gradlew testStandardDebugUnitTest`
in `apps/app/android`; `client.yml` adds that command in step 1. New strings go into
both ARB files; strings that Kotlin shows without the Flutter engine (notifications,
overlay) go into `values/strings.xml` and `values-zh-rTW/strings.xml`, and a test
checks that both have the same keys. Step 0 comes first, then step 1. Steps 2, 3, 5, 6
and 7 can then run in any order; step 4 needs step 3. Step 8, the owner's device
acceptance, needs all of them; step 9 deletes the old app only after that acceptance,
then closes the milestone.

**Defaults the owner accepted on 2026-11-26.** The sources left these points open.
The steps below use them.

- **A. Pairing v2 and v1 (steps 0, 2).** The approval page of pairing v2 is a route of
  the `apps/app` Web build, which is served only from M11; `apps/web` gets no new work
  (P14). So M8 builds v2 completely and keeps v1 (the `pirc://pair?url=&token=` link
  and the Devices page that shows it) working: the Android app scans and opens v1
  links. Until the approval page is served, the app's v2 entry is hidden behind the
  define `PIRC_PAIRING_V2` (off by default; tests turn it on), and the two v2 routes
  without identity stay behind forward auth, so M8 opens no public route that nothing
  uses yet. M11 deploys the Web build, switches the app to v2 only, and deletes v1
  (`POST /api/devices` returning a token, the link, and the Devices page "Pair a new
  device").
- **B. Token rotation (A7, steps 0, 2).** `POST /api/device/rotate` gives a new token
  for the same device record and starts new idle and maximum windows (7 and 30 days),
  so a phone that is used at least once a week never pairs again. Rotation never adds
  or extends a management grant or a capability.
- **C. Who applies notification preferences (steps 0, 3).** The Gateway applies them
  per push target before it sends anything, so a muted category is never sent and Web
  Push (M11) uses the same settings.
- **D. Digest (steps 0, 3).** Items at level "digest" are not pushed one by one. The
  Gateway sends one summary push per target at the digest time (default 18:00 in the
  target's time zone) and one at the end of quiet hours, each only when there are new
  items. Quiet hours default to off.
- **E. What a notification can answer (steps 3, 4).** Only agent questions
  (`interaction_created`) and missed schedule runs get option buttons and the
  overlay, as in the old app. Pot model approvals (E25), budget requests, handovers
  and observation notifications open the app on their sheet or the Activity tab, with
  no preselected answer.
- **F. Release signing (step 9).** The cutover moves the signing of the old app
  (environment variables `PIRC_ANDROID_KEYSTORE`, `PIRC_ANDROID_STORE_PASSWORD`,
  `PIRC_ANDROID_KEY_ALIAS`, `PIRC_ANDROID_KEY_PASSWORD`, `PIRC_ANDROID_REQUIRE_SIGNING`)
  into `apps/app/android/app/build.gradle.kts`, so `release.yml` keeps making a signed
  APK. Distribution and the production key are still M14.

**More defaults the owner accepted on 2026-11-26.**

- The old app is not considered in use: the new app registers only
  `pirc://pair`, and sharing a link with the old app installed is not handled.
- CI has the signing secrets (`PIRC_ANDROID_KEYSTORE`, `PIRC_ANDROID_STORE_PASSWORD`,
  `PIRC_ANDROID_KEY_ALIAS`, `PIRC_ANDROID_KEY_PASSWORD`,
  `PIRC_ANDROID_REQUIRE_SIGNING`), so `release.yml` keeps producing a signed APK.
- Every user installs the new app fresh; no token or data is moved from any earlier
  build and no hint about the old app is shown.
- The warning about a token's end uses its effective expiry,
  `min(last use + the idle window, the maximum window)`, not the maximum alone; a
  token already past its idle window sends the app to pairing with "Pairing expired;
  your settings are kept".
- A send from the quick-reply overlay takes control when another device holds it,
  as the composer's send does; if that fails the overlay shows who holds it and
  offers the full conversation.
- Push settings list the installed UnifiedPush distributors and preselect the only
  one; with none installed they show how to install one (for example ntfy) and
  keep push off.
- Each push target carries `digestAt` (local `HH:MM`, default 18:00) beside the
  levels.
- Categories: `needs_you` is agent questions, missed runs, model approvals, budget
  requests and handovers; `done` is a completed schedule, a pot's reply and an
  observation notification; `progress` is a pot opening work and work progress;
  `calendar` is calendar reminders.
- Quiet hours may cross midnight (end before start); the summary goes out when
  they end, and a Gateway that was offline sends it on its next tick.
- The old app is deleted only after the device acceptance of step 8.

**Not in M8:** the live progress notification (C § 6.3 "即時進度"), iOS, and Gateway
push relays. Real remote push delivery (UnifiedPush through a public distributor, Web
Push) is tested only by the owner: the owner declined third-party relay testing, so
an agent never runs it.

**Progress (2026-11-27).** Steps 0–5 and 7 are built, reviewed and committed: step 0
`64d4b50e`, 1 `73b06b57`, 2 `1bc244fe`, 3 `4d5d06f1`, 4 `3af79804`, 5 `a0153952`, 7
`462ba176`. Step 6 has the scripts channel, the isolation of message documents and the
moved fixtures (`3ac162b9`), and the core of the document runtime (`31731564`). The rest
of step 6 (navigation, the window manager, the document view and the app wiring) waits,
because 0.11.0 has no place that opens a script document (owner decision, 2026-11-27; see
[m8-step6-port.md](archive/m8-step6-port.md)). The owner first confirmed sections A–D of
[step 8](archive/m8-step8-acceptance.md), authorized the cutover, and on 2026-11-28
confirmed that E–F also passed on a physical device. Optional G1 is not recorded
as passed. Step 9 removed the old app in `34a49c41`, after verifying both debug
builds and the new signed release build in CI. At the cutover revision,
[Client](https://github.com/mozufu/pirc/actions/runs/46010197541) (both debug APKs,
Web build and Kotlin tests) and
[Release setup](https://github.com/mozufu/pirc/actions/runs/46010266253)
(signed standard release APK, validation only, no release) passed. The subsequent
[Check](https://github.com/mozufu/pirc/actions/runs/46013278877) at `a136de2e`
passed: 551 Gateway tests and 232 Linux conformance tests, with six existing
ignores. Both the code cutover and the required physical acceptance are complete.

Choices made while building, to confirm in step 8:

- A `links` channel (`org.mozufu.pirc/links`) receives `pirc://pair` and opens the
  browser; it is not in the channel list above.
- Failed and waiting schedule runs are `needs_you`.
- Update pushes (answered, refresh) follow the levels: none at `digest` or `off`, silent
  during quiet hours.
- `lockScreen: hidden` uses a secret notification. `title` hides the text only while
  Android's lock screen hides sensitive content; Settings → Notifications says so.
- The overlay opens only after the compact read shows a question with 1 to 3 choices or a
  run that is still missed, never during quiet hours, and the notification is always
  posted as well.
- The overlay's send takes control (`POST …/control/acquire` with `force`) and asks first
  when the holder acted in the last 30 seconds, as the composer does.
- Files: 11 MiB per file, at most 16 files and 64 MiB at once. `file_selector` and
  `share_plus` stay for macOS and the Web.
- Message documents keep storage and cookies in memory only, per document.
- Kotlin notification and overlay text follows the system language, not the app's
  language setting.

0. **Backend additions** (Gateway; done before steps 2–4 need them).
   1. _Pairing v2._ App-initiated and bound to a challenge, built on the request
      store of `management.rs` (`/api/native-management/requests`), not as a second
      copy of it.
      - `POST /api/pairing/requests` with `{ deviceName, platform, challenge }`
        (`challenge` is the hex SHA-256 of a verifier that only the app holds) needs
        no identity. It returns `{ id, expiresAt, approvePath }`. A request lives 10
        minutes; at most 20 are open at one time, and more are refused with 429.
        Known limit: anyone who can reach these routes can keep 20 requests open and
        so delay pairing; the owner then waits up to 10 minutes or pairs with v1.
      - `GET /api/pairing/approvals/{id}` and `POST …/{id}/approve|deny` accept only
        a browser identity, as the management approval does. The approval binds the
        request to that user and returns a 6-digit confirmation code, shown only in
        the browser.
      - `POST /api/pairing/requests/{id}/claim` with `{ verifier, code }` needs no
        identity. It returns `202` while the request waits, `{ device, token }` once
        approved and the code matches, and `410` when denied or expired. Five wrong
        codes end the request. The token is the same `pirc_dev_` token as v1, with
        the same limits (10 phones, `Cache-Control: no-store`).
      - The two routes without identity still need a trusted proxy peer and an
        allowed `Host`. Until M11 they stay behind forward auth like every other
        route (default A). In M11, `docs/deploy/` and the Traefik example in
        `gateway-and-node.md` gain the router that sends exactly these two paths to
        the Gateway without forward auth.
   2. _Rotation_ (default B): `POST /api/device/rotate` (device token only) returns a
      new token for the same device ID, name and push targets, and sets the new
      deadlines. The old token works until the new one is first used or 5 minutes
      pass, so a lost response does not leave the phone without a token.
      `GET /api/device` already returns `expiresAt`; it gains `idleExpiresAt`.
   3. _Notification preferences_ (defaults C and D). Each push target gains
      `{ levels, quietHours, timeZone, lockScreen }`. `levels` maps the D20
      categories `needs_you`, `done`, `progress` and `calendar` to `immediate`,
      `digest` or `off` (defaults: immediate, digest, off, immediate). `quietHours`
      is `{ start, end }` or null (it may cross midnight; the summary then goes out
      when it ends), and `digestAt` is `HH:MM` (default 18:00 in the target's zone). During quiet hours `needs_you` is sent as a silent
      notification and `calendar` is sent at its own level (the user set the
      reminder for that time); `done` and `progress` items that would be sent at
      once are held. The summary at the end of quiet hours lists the held items and
      the digest items, and nothing else. `lockScreen` is `hidden`, `title` or `full` (default
      `title`). `PATCH /api/push/subscriptions/{id}` changes them with a revision.
      Every sender (interactions, schedules, calendar, pots) names its category; the
      digest sender is new.
   4. _Push payload._ Question pushes add `expiresAt`, `category` and at most 3
      choices (`{ id, label }`) when the question is a single choice with 3 or fewer
      options; other questions send no choices. Pot pushes name their target
      (`{ potId, threadId }`, `{ activityNotificationId }`, `{ approvalId }`,
      `{ budgetRequestId }`). A missed-run push adds `runId` to its schedule target,
      so the background client can read the run. The push still holds no secret, and the app still
      fetches state before it shows any answer (C § 6.2).
   5. _Compact state for the background client._ `GET /api/sessions/{id}/interactions/{iid}`
      returns `state` (`pending`, `answered` or `expired`), `epoch`, `question`,
      `choices`, `expiresAt`, `controlHolder` and `answeredBy`
      (`{ deviceName, at }` or null). `GET /api/schedules/{id}/runs/{runId}` returns the run's state, time and
      reason. Both are small and need no session snapshot. `answeredBy` is also added
      to the `interaction_answered` push so other devices can say who answered.
      Done when: Gateway tests for each route and each refusal (no identity on an
      approval, a wrong code, a sixth code, an expired request, the 21st request, a
      rotated old token after first use of the new one, a category set to off, quiet
      hours, the digest), and every route is in `gateway-and-node.md`.
1. **Kotlin base, credentials and background client.**
   - Add the Kotlin dependencies once: OkHttp, UnifiedPush connector, ML Kit code
     scanner, `androidx.javascriptengine`, and JUnit with Robolectric for tests (the
     versions in the old app's `build.gradle.kts`).
   - `credentials` channel: the Keystore store of the old `CredentialStore.kt`
     (AES-GCM, alias `pirc-device-token`). On Android it replaces
     `flutter_secure_storage` (M6 default A); macOS keeps the Keychain through
     `flutter_secure_storage`. No token is moved from the store of the M5–M7 builds
     (P5): a phone that ran one of them pairs again.
   - Background client: one OkHttp factory (redirects off, `Authorization: Bearer`,
     `X-Pirc-Client: pirc-app/<apiVersion>`, `X-Pirc-Request: 1` on every non-GET, a
     proxy hook for M12). It reads only the compact routes of step 0.5 and sends
     answers and schedule decisions with a client-generated command ID. It never
     re-sends a request whose outcome is unknown (N8); it reports "Not sure it
     arrived" instead. A `401` is a known refusal, not an unknown outcome: the client
     reads the token from the Keystore again and, only if it changed (the app rotated
     it in the meantime, step 2), sends the request once more with the new token.
   - `pirc_render` calls `dev.pirc.mobile/gateway` for `imageCapabilities` and
     `normalizeAvif`; this step renames that call to `org.mozufu.pirc/images`. Step 7
     adds the Kotlin side.
     Done when: Kotlin tests for the store (save, read, delete), for the request
     headers, for redirects being refused and for a `401` (retried once only when the
     stored token changed); a Dart test
     that the app reads its token through the channel; `client.yml` runs the Kotlin
     tests.
2. **Pairing on Android.**
   - QR scanner (`scanner` channel, ML Kit code scanner as in `BarcodeScanFlow.kt`)
     and the `pirc://pair` intent filter. Both feed the pairing page of M6 step 2. A
     v1 link pairs as today (default A).
   - Pairing v2 in the app, shown only when `PIRC_PAIRING_V2` is on (default A): the
     user gives the Gateway address (typed, or a QR code
     that holds only the address). The app creates a request, shows the device name
     and "Open in a browser to approve", opens `approvePath` in the browser, and asks
     for the 6-digit code shown there. It claims with the verifier and the code. The
     states are waiting, approved, wrong code, denied and expired, each with its own
     text and a way to start again.
   - The approval route `/?pair=<id>` of the Web build (as `/?nativeManagement=<id>`
     in M6 step 15): device name, platform, the device lifetime and Approve and
     Deny; after Approve it shows the code in large digits. It is tested here and
     served from M11.
   - Rotation (default B): when the app comes to the foreground and less than 23 days
     of the maximum window remain, it rotates once and saves the new token before it
     uses it. The idle window needs no check, because every use resets it. If rotation
     fails, Settings → this device and the drawer user row show "Pairing ends on
     <date>. Open pirc on this phone before then, or pair again." once less than 3
     days of the effective expiry (the earlier of the idle and maximum windows)
     remain; an expired token goes to pairing with "Pairing expired; your settings
     are kept" (see the defaults below).
     Done when: tests for the scanner result, the deep link, each v2 state, a wrong
     code, the approval page (approve, deny, expired), rotation (saved before use,
     a lost response) and the warning.
3. **Push and notifications.**
   - `push` channel: UnifiedPush registration as in `PushRegistration.kt`
     (distributor choice, enable, disable, a retired instance). The app sends the
     endpoint to `POST /api/push/subscriptions` with `kind: unifiedpush`.
   - Push receipt runs in Kotlin without the Flutter engine. The service reads the
     compact state (step 0.5) and then shows, updates or removes the notification.
     It never shows choices for state it could not read.
   - Notifications follow C § 6.3: collapsed (title and question, "Answer…" and "Open
     conversation"); expanded with at most 3 choices; a missed run with "View and
     run" and "Skip…"; "answered on <device>" with removal after 5 seconds; the lock
     screen version from `lockScreen`. Android notification channels follow the
     four D20 categories. Calendar reminders are pushes from the Gateway, as now.
   - A tap opens the app directly (no service in between). The app shows "Reconnecting
     and checking the latest state" with no buttons, then one of the five results of
     C § 6.2: still open (conversation and answer sheet with the tapped answer
     preselected; only "Send answer" sends), already answered (by whom and when),
     expired, controlled on another device (with "Take control"), offline (the
     preselection is kept, only "Retry"). Pot pushes open their target (default E).
   - Settings → Notifications (C screenshots 11 and 30): push on or off, the
     distributor (installed ones, the only one preselected; with none, how to install
     one and push off), the four levels, `digestAt`, quiet hours, the lock screen choice, "Send test",
     the notification permission (Android 13+), which is asked only from this page or
     the first question, and the quick-reply overlay switch (step 4). The switch opens
     the system page for "Display over other apps" when that permission is missing,
     and shows off until it is granted.
     Deletes: the M8 placeholder text in `more_pages.dart`.
     Done when: Kotlin tests for each push kind (shown, updated, removed, state not
     readable), the lock screen versions and the channel of each category; Dart tests
     for the five results, each pot target and the settings page (save, conflict);
     goldens of the settings page.
4. **Quick-reply overlay.** An overlay service drawn by Kotlin above other apps (C
   § 6.4, screenshots 13–15 and 28), shown for a question push or a missed-run push
   (default E) when the overlay switch of step 3 is on, the user has granted "Display
   over other apps" and the screen is not locked. Otherwise the normal notification
   is shown, as the old app does (`isKeyguardLocked`).
   - It opens with "Checking the latest state…" and all buttons disabled. After the
     compact read it shows the choices, a send button and the control source
     ("Control: this device" or the device that holds it). Sending takes the control lease when another device holds it (as the composer's
     send does in M4 step 13) and sends the answer through the background client; if
     the takeover fails it shows who holds control and opens the full conversation.
   - A missed run shows the schedule, the planned time and the reason, with "Run now"
     and "Skip". Before either, the overlay reads the run again (step 0.5) and sends
     the decision, with a command ID, only if the run is still missed; otherwise it
     shows the run's current state.
   - States: checking, ready, sent (closes by itself), answered elsewhere (result and
     "OK"), expired, offline, no control, and "Not sure it arrived". Close does not
     answer; the item stays in "Needs you". The top right opens the full
     conversation.
   - The overlay uses the token colours and type of `tokens.json`, in light and dark.
     Done when: Kotlin tests for each state, for the lease and command ID of a send,
     for a missed run (run, skip, no longer missed) and for the fallback to the
     notification (switch off, no permission, locked screen); screenshots of each state next to C 13–15 and 28 in the commit, with each
     difference listed.
5. **Files, sharing and input.** `files` channel: the system picker for attachments
   and project files (replaces `file_selector`), the save picker for downloads and
   documents, share (replaces `share_plus` on Android), images from the clipboard,
   and images dropped onto the composer. The `FileProvider` authority is
   `${applicationId}.files`.
   Deletes: the M8 note in `attachments.dart`; `file_selector` and `share_plus` on
   Android, if no other platform uses them.
   Done when: Dart tests with the fake channel for each entry point and for a refused
   or cancelled pick; Kotlin tests for the save picker and the clipboard read.
6. **Documents and the script runtime (tier 3).** Rebuild the old `live/document_*`
   files on `pirc_client` inside `pirc_render_document`, and install
   `RenderHost.documentRuntime` in `apps/app` on Android only (Web and macOS keep
   null until M11).
   - Kotlin `scripts` channel: the `JavaScriptSandbox` host, script resources,
     document cookies and document storage, as in `NativeDocumentScripts.kt` and the
     files next to it.
   - **Opaque origin for message content.** A document or script that comes from a
     message or a tool result runs with an opaque origin. It never receives the
     device token or the Gateway's cookies. Its cookies and storage are kept per
     document and never shared with the Gateway origin or with another message.
     Remote images and media load only after the user taps them. The old
     `PairedOriginPolicy.kt` is not ported.
   - Split the dialog top-layer layout and the script callbacks out of
     `native_html.dart` into `pirc_render_document` (left for M8 by M5 step 2.4), so
     that the import-graph test still finds no tier-3 file in the chat surface.
   - Move `apps/android/tool/parity/fixtures/` to `packages/pirc_render/test/fixtures/parity/`
     and change the four tests that read it. The `apps/web/tool/parity/*.mjs`
     scripts, which write to `apps/android/build/parity`, were left broken until M11
     deleted `apps/web` (P13, P14; done 2026-12-10).
     Done when: the moved tier-3 tests pass with `-t tier3`; new default-suite safety
     tests show that a message document gets no token, no Gateway cookie and no
     storage of another message; the import-graph test passes.
7. **Media, AVIF and canvas fonts.** `media` channel: recording playback and HTML
   media (play, pause, seek, save), as in `RecordingPlayer.kt` and
   `HtmlMediaPlayer.kt`, including WebM. `images` channel: `imageCapabilities` and
   `normalizeAvif` (`NativeRasterImages.kt`). `fonts` channel: the canvas text fonts
   (`NativeCanvasTextFonts.kt` and the two font files next to it).
   Done when: Kotlin tests for each channel; a Dart test that an AVIF image is shown
   when the channel reports support and falls back when it does not.
8. **Device acceptance (the owner, on a physical phone with a real account).**
   From [Carried-over items](#carried-over-items): pairing (v1 link and QR, rotation),
   streaming, cancel and reconnect, panels, management consent; keyboard and CJK IME,
   safe areas, rotation, background, low memory; notifications on the phone's own
   Android version (permission, lock screen, quiet hours, the overlay); calendar
   reminders; full multi-line approval bodies and labels, browser takeover, WebM
   playback; the release build. Remote push delivery is part of this list only if the
   owner chooses to run it.
   Done when: every result is recorded in the status table's Notes; a skipped check
   is not a pass (N8).

9. **Cutover: delete the old app, then close.**
   - Delete `apps/android` and `.github/workflows/android.yml`. Remove `apps/android`
     from the root `pubspec.yaml` workspace and regenerate `pubspec.lock`.
   - Signing (default F): port the old signing block into
     `apps/app/android/app/build.gradle.kts`. `release.yml` builds the `standard`
     flavor of `apps/app` (and the `tailscale` flavor, still the same app until
     M12) and keeps its checks; `release-setup.yml` and `scripts/release-ci.ts`
     check `client.yml` instead of `android.yml` and name `org.mozufu.pirc`.
   - `scripts/version.ts` and `scripts/test/version.test.ts` read
     `apps/app/pubspec.yaml`. Delete `scripts/e2e/jvm.mjs` and
     `scripts/prepare-native-first-send.py` (they compile the old Kotlin core); the
     e2e scripts that use `apps/android/tool/parity/test_browser.mjs` move that file
     to `scripts/e2e/` or drop the check.
   - Docs: `README.md`, `docs/README.md`,
     `docs/development/{localization,first-send-acceptance,releasing}.md`,
     `docs/guides/session-ui.md`, `fixtures/timeline/README.md`,
     `scripts/e2e/README.md`, `fixtures/mobile-parity/.gitignore` and
     `.prettierignore` no longer name `apps/android`. In `client.md`, the layout
     table drops `apps/android`.
     Deletes: `apps/android` (about 17,000 lines of Kotlin and the old Flutter UI),
     `android.yml`, the two old e2e scripts.
   - Record the last commit that contains `apps/android` in
     `docs/development/historical-records.md` with `git show` examples, as M1 step 3
     did for the old plans.
   - Goldens of every screen that M8 added or changed (pairing v2, the approval page,
     Settings → Notifications, the reconnect page and the five results) at the four
     widths, light and dark; the ARB key test and the `strings.xml` key test pass.
   - Update the status table.
     Done when: `rg -n 'apps/android' --glob '!plans/**'` finds only history
     (`CHANGELOG.md`, `docs/development/historical-records.md`); `flutter analyze` and
     the default suites pass for the workspace; both debug APKs and a signed release
     APK build in CI.

## M9 Security review and hardening

Steps and details: [security.md](security.md). Before the release, pirc as it
stands (pots, the Flutter client, the Gateway and the nodes) is reviewed, fixed and
brought up to date. The backend decides every effect at the moment it happens; tests
assume the model does whatever injected text says.

0. Baseline, milestone numbers outside `plans/`, inventory of sources and sinks.
1. Review in six parallel parts: authorization and revocation, provenance and
   dispatch, memory and long-lived state, execution boundary, earlier findings,
   dependencies and supply chain.
2. Authorization at the point of effect; one-time approvals bound to the operation.
3. Trust levels, effect classes, per-pot presets and the gate (P29, P40); an
   external content reader (P30).
4. Memory provenance (P26).
5. Capability combinations at pot configuration.
6. Browser and sandbox isolation for native installations, per platform. M10 owns the container spike.
7. Remaining fixes in priority order.
8. Dependencies, `cargo deny` in CI, `SECURITY.md`.
9. Adversarial tests with a scripted model that obeys injections.
10. Close.

## M10 Versions and updates

Steps and details: [updates.md](updates.md). **M10A** delivers release
information from GitHub, advisories and manual update guidance (steps 0–4 and 7). **M10B**
delivers Docker and operator-approved graceful replacement (steps 5–6) after
M10A's verification passes. M10 checks Compose without the new Web app; the
complete Compose install is accepted in M11. Data is kept across updates
starting from an installed 0.11.0 (P24).

0. Release index and release file formats, parser (Rust and Dart, shared fixtures),
   validation script, and the spike on verifying GitHub release attestations.
1. Gateway checks for updates; `GET /api/updates`.
2. Clients show compatibility, advisories, new releases; `426` names the matching
   release.
3. Schema migrations from the release on.
4. State bundle format, shared with M13 export (and a later import).
5. Docker install for Linux hosts: Docker installs and updates, the agent sandbox
   stays the security boundary; spike for the sandbox in a container, images,
   Compose file, `pirc-updater` (P31, P36).
6. Graceful update: consent (P37), required-host policy (P38), download and verify,
   preflight, drain, back up, swap, restart, migrate, resume, roll back.
7. Release pipeline (part of M10A, before M10B): immutable releases with
   `pirc-release.json`, the release index on `main`, advisories and withdrawals as
   index commits (P28, P39).

## M11 Web and macOS cutover

Goal: the Flutter Web build is the Web client of every install (release archives, Nix
and Docker Compose), with notifications through Web Push, agent HTML kept out of the
app's origin, and the Web screens a phone needs to pair and to approve. The macOS
desktop target builds in CI, ships as an unsigned app and works like a phone that has
no background push. Pairing v2 is the only way to pair, and v1 is deleted last.

Specification: [client.md](client.md#web-build-m11) (Web build) and
[client.md](client.md#rendering) (rendering); P14, P15 and P34 (Web iframe, macOS
rendering); P48 (bound grants); P66 and P69–P73 (node-host participants, the
Android APK update); P74 (the owner's M11 calls); [updates.md](updates.md) (Compose,
`compose-test.sh`, the bound `updates:apply` grant);
[reverse-proxy.md](../docs/deploy/reverse-proxy.md) and
[docker.md](../docs/deploy/docker.md).

**Closed on 2026-12-26 (the owner).** The owner paired their phone with
`0.11.0-alpha.1` through pairing v2, accepted it, and closed the milestone; step 17
removed v1. The steps below keep the text they were planned with. The device checks of
steps 15 and 16 that have no record are not passed: they are listed in
[Carried-over items](#carried-over-items).

**Started on 2026-12-22.** The owner accepted the M13 UI pass (gate G4), which P74
put before M11. UI work from [app-ui-f.md](app-ui-f.md) and [polish.md](polish.md)
may still touch the same files: the pairing screen
(`apps/app/lib/src/connection/connection_screens.dart`, `pairing_widgets.dart`),
Settings → Notifications and Devices. An M11 step that edits one of them starts from
the latest `main` and uses the shared components those pages have now (`PircTopBar`,
the grouped rows and switches, `PircInlineNotice`, `PircToast`). Every surface it adds
(the Web Push group, the "pair a phone" panel, the macOS notification settings)
goes through the UI gate (P72, [app-ui-consistency.md](app-ui-consistency.md#ui-gate)):
styled components, open menus and sheets in tests, both ARB files.

**Conventions.**

- Dart code that exists only on the Web build follows
  `apps/app/lib/src/platform/web_page*.dart`: an interface, a stub, a `package:web`
  implementation chosen with `if (dart.library.js_interop)`, and a fake for tests.
  The app's pages are hash routes (`/#/work`); only the two approval links
  (`/?nativeManagement=`, `/?pair=`) are query parameters of the real address.
  The service worker is `apps/app/web/sw.js`. Its tests run under
  `scripts/test` with `bun test` (a fake worker scope), so `bun run check:base`
  covers them.
- New strings go into `app_en.arb` and `app_zh.arb`; run `flutter gen-l10n`.
- Agents never send real pushes and never run third-party relay tests (M8
  decision, repeated by P74). Real Web Push delivery is the owner's device check.
  Agent tests use the fake push service
  (`crates/pirc-conformance/src/fake_push.rs`) and simulated `push` events.
- Docker is not started locally: Compose checks run in `docker.yml` on Linux CI.
  Conformance snapshots come only from Linux CI logs.
- Releases, tags and `release/index.json` are the owner's. Steps 15 to 17 say what
  an agent prepares and what the owner does.
- Each step is pushed on its own and leaves `main` building. Step 1 comes first
  (the harness the later steps extend). Steps 2, 7, 9, 11 and 14 do not depend on
  each other. Step 3 needs 2; step 4 and step 6 need 1; step 5 needs 1 and 4; step 8
  needs 6 and 7; step 10 needs 9; steps 12 and 13 need 11; step 14 needs 3 to 6;
  step 15 needs 3, 8, 10, 12 and 13; step 16 needs 15; step 17 needs 16.

### Where things stand (read on 2026-12-18, checked again on 2026-12-22)

| Outline item                                       | State                 | What was found                                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
| -------------------------------------------------- | --------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Flutter Web build, self-hosted CanvasKit and fonts | done                  | `apps/app/tool/build_web.sh` (`300d41f4`); fonts mirrored in `apps/app/web/fonts`; Traditional Chinese fallback (`3b910a01`, `d1d3c1c4`)                                                                                                                                                                                                                                                                                                                                                 |
| CSP without inline scripts, cache headers          | done                  | `apps/app/web/index.html` (`4d2c06f2`), `apps/app/test/web_shell_test.dart`; the nginx module in `nix/module.nix` (`c1d846c2`); the manifest request sends credentials (`5ffb6bbb`)                                                                                                                                                                                                                                                                                                      |
| Packaging: archives, Nix, Svelte client deleted    | done                  | `scripts/package-release.ts`, `nix/web.nix`; the Svelte client was removed in `4df09fe2`                                                                                                                                                                                                                                                                                                                                                                                                 |
| Service worker with build ID                       | done                  | P80 (`07ea0ff0`): `apps/app/web/sw.js`, filled in by `tool/generate_web_sw.py`, registered by `flutter_bootstrap.js` after the first frame for every visitor; it deletes the old client's `relay-*` caches. Step 2 added the push, click and language parts and a Reload that starts the new build. Tests in `scripts/test/web-sw.test.ts` and `scripts/e2e/web-bundle.mjs`                                                                                                              |
| Web Push, Gateway side                             | done                  | `crates/pirc-gateway/src/push.rs`: VAPID keys made once and kept in `<state>/vapid.json` (or `PIRC_VAPID_*`), `kind: "web"` subscriptions, `/api/push*` routes, RFC 8291 payloads, per-target preferences. `vapid.json` is in the state snapshot (`crates/pirc-bundle/src/state.rs`). Tests: `crates/pirc-conformance/tests/push.rs`                                                                                                                                                     |
| Web Push, app side                                 | done                  | `apps/app/lib/src/platform/web_push*.dart`, `notifications/web_push_controller.dart` and `settings/web_push_group.dart`; tests in `apps/app/test/web_push_test.dart` and `scripts/e2e/web-bundle.mjs`. Delivery by a real push service is Device acceptance W3                                                                                                                                                                                                                           |
| Agent HTML in a sandboxed iframe (P15)             | built, no entry point | `apps/app/web/sandbox.html` and `apps/app/lib/src/document_frame.dart` (step 5); a document runs only where the browser enforces `Connection-Allowlist` (Chromium 157 or newer); `work/result_reader.dart` shows any artifact kind but markdown, code and table as "unsupported"; the Gateway serves no documents (M8 step 6 note, [m8-step6-port.md](archive/m8-step6-port.md))                                                                                                         |
| Relative URLs and remote media in messages         | done                  | Step 4; the rules are in [client.md](client.md#rendering). Tests in `pirc_render`, `web_content_test.dart` and `scripts/e2e/web-bundle.mjs`                                                                                                                                                                                                                                                                                                                                              |
| Links in messages                                  | done                  | inert on every platform (`apps/app/test/message_links_forms_test.dart`)                                                                                                                                                                                                                                                                                                                                                                                                                  |
| Web-only screens                                   | done (step 6)         | management approval `/?nativeManagement=` (`ManagementApprovalScreen` in `settings/devices_page.dart`) and pairing v2 approval `/?pair=` (`settings/pairing_approval.dart`), opened from the address by `router.dart`; the QR of the Gateway address on the Web Devices page (`settings/pair_phone_panel.dart`); the manifest locks no orientation and Chrome finds the page installable; Web update consent (`285e7fba`). Checked by `scripts/e2e/web-pairing.mjs` and `web-bundle.mjs` |
| Pairing v2                                         | done (step 8)         | Gateway routes always on (`crates/pirc-gateway/src/management/pairing.rs`); the app pairs with v2 only (`connection/connection_screens.dart`; v1 removed in step 17); macOS opens the approval page through the `links` channel of `macos/Runner`. Checked by `apps/app/test/pairing_v2_test.dart`                                                                                                                                                                                       |
| Proxy rule for the two routes without identity     | done (step 7)         | `nix/module.nix` (`exposePairingRoutes`) and `docs/deploy/reverse-proxy.md` ("Pairing routes"), reviewed by `scripts/e2e/v2-proxy-config.mjs`                                                                                                                                                                                                                                                                                                                                            |
| `/api/hints` takes the Web client's `client=`      | done                  | `open_hints` in `crates/pirc-gateway/src/sockets.rs`, test in `crates/pirc-gateway/src/pots/tests.rs`; checked in a browser by `scripts/e2e/web-bundle.mjs`                                                                                                                                                                                                                                                                                                                              |
| Compose with a Web service                         | done (step 9)         | `deploy/docker/compose.yaml` runs `web` on `127.0.0.1:8788` with the `pirc-web` image; `PIRC_WEB_IMAGE` in `crates/pirc-updater/src/images.rs`; accepted in CI with the updates at step 10 (2026-12-24)                                                                                                                                                                                                                                                                                  |
| Bound `updates:apply` approval in a real browser   | built, not accepted   | `docs/deploy/docker.md` "Approve in a browser"; Web consent `285e7fba`; the real browser check is M11 (P48)                                                                                                                                                                                                                                                                                                                                                                              |
| macOS target                                       | built in CI (step 11) | `apps/app/macos`: bundle ID `org.mozufu.pirc`, arm64, ad-hoc signing, device token in the login keychain, Dock icon and links channels. The `macos` job of `client.yml` tests, builds and uploads it. Notifications channel (step 12); no files, scanner or media channel                                                                                                                                                                                                                |
| macOS release asset                                | released              | `scripts/package-macos-app.ts`, run by `release.yml` and `client.yml`; `docs/deploy/macos-app.md` (step 13). Published with `v0.11.0-alpha.1` (2026-12-26). Check M1 is open                                                                                                                                                                                                                                                                                                             |
| macOS note for script-bearing HTML                 | done (step 11)        | `apps/app/lib/src/scripts_note.dart`, on every platform; `apps/app/test/scripts_note_test.dart`                                                                                                                                                                                                                                                                                                                                                                                          |
| Notifications while macOS runs                     | done (step 12)        | `apps/app/lib/src/notifications/local_notifications.dart`, `settings/local_notifications_group.dart` and `NotificationsChannel` in `macos/Runner`; tests in `apps/app/test/local_notifications*_test.dart`. The owner's check M3 is open                                                                                                                                                                                                                                                 |

### Steps

1. **Browser smoke test of the production bundle.** Add `scripts/e2e/web-bundle.mjs`
   (listed in `scripts/e2e/run-all.mjs` and `scripts/e2e/README.md`). It serves
   `apps/app/build/web` behind the local proxy adapter (`startAdapter` in
   `scripts/e2e/lib.mjs`) in front of a real Gateway and Node, opens the page in
   headless Chrome (`findChrome` in `scripts/e2e/browser.mjs`) and checks: the app
   boots with no CSP violation and no request to another origin; the `/api/events`
   and `/api/hints` sockets connect with the `client=` query; the signed-in app is
   shown. Run it in the `release` job of `check.yml`, which already has the Gateway
   and Node executables and Chrome (`.github/actions/browser-deps`); the pinned
   Flutter SDK and `tool/build_web.sh` are added there. `client.yml` has neither Rust
   nor a trigger for Gateway changes. If the job then comes near its 45 minutes, give
   the script a job of its own. The app paints on a canvas, so the script reads the
   semantics tree, not page text.
   It also covers the app shell of P80, which so far was checked in a browser by hand:
   the worker installs, a reload with the network off opens the app, and no `/api/`
   answer is in Cache Storage.
   Later steps extend this script.
   Done when: the script passes in CI; a test-only copy of `index.html` with an
   inline script makes it fail, and so does a worker that stores an `/api/` answer.
   Changes: none to the API, node protocol or schema.
   Deletes: the carried-over item "`/api/hints` refuses any query key ..." (fixed,
   see the table above).

2. **Service worker: Reload and push.** The app-shell worker exists (P80; plans/client.md,
   "Cached first paint and the app shell"): the template `apps/app/web/sw.js`, the
   build ID and file list from `tool/generate_web_sw.py`, the registration in
   `flutter_bootstrap.js` and the removal of the old client's `relay-*` caches. This
   step adds to that file and changes none of its caching rules.
   - First, as its own commit: **Reload** (the update banner, About and the "too old"
     page, `WebPage.reload`) must start the new build. Today it only reloads the page,
     and the new build's worker keeps waiting while a page of the old build is open, so
     the files still come from the old build's cache. Reload asks the browser to check for
     a new worker, waits until it is installed (the button shows progress), tells it to
     take over (a message; the worker calls `skipWaiting` only then), and reloads once
     it controls the page. Without a worker, or when none is waiting, it reloads as
     now; an install that fails is said in words. A new build still never takes over by
     itself. The same Reload is on the page shown when the Gateway refuses this app
     as too old (`upgrade-reload` in `connection_screens.dart`), where it is the only
     way on.
   - Port the push, interaction and click logic of the old worker
     (`git show 4df09fe2^:apps/web/public/sw.js`), with the differences below.
   - What the worker must remember between starts (answered questions, the app's
     language) lives in a cache whose name does not start with `pirc-shell-`, because
     `activate` deletes those of other builds. It holds IDs and times, never message
     text, and is bounded as in the old worker.
   - Payloads as `payload_text` in `crates/pirc-gateway/src/push.rs` writes them:
     `title`, `body`, `tag`, `target`, `at`, `category`, `silent`, `lockScreen`, and
     for questions `kind`, `sessionId`, `interactionId`, `interactionEpoch`,
     `choices`, plus `text: {key, args}`. The worker renders `text` with a small
     Traditional Chinese table when the page told it the app's language is Chinese,
     and falls back to the English `title` and `body` (owner answer 3). `silent: true` shows the notification
     with `silent`; `lockScreen` has no web counterpart and is ignored. A push that
     shows nothing (an answered or refresh push for a question that has no
     notification) must not make Chrome show its own "updated in the background"
     notice; check this in Chrome and, if it does, show a silent notification that
     closes itself (assumption, not measured).
   - A click maps the push `target` to a location the router already understands
     (`NotificationOpen.parse` in `apps/app/lib/src/notifications/notification_open.dart`)
     behind `#`,
     with the same table as `PushNote.kind` in
     `apps/app/android/app/src/main/kotlin/org/mozufu/pirc/notifications/PushNote.kt`.
     A question opens `/notification?session=&interaction=&epoch=`, which checks
     the question before anything can be answered. A click focuses an open window
     and posts it the target; with no window it opens the location. The old
     worker's "do not notify while the user looks at that session" rule stays,
     using the router's session location.
   - One shared fixture, `fixtures/push-targets/targets.json` (payload target to
     location), is read by the worker's test, by a Dart test of `NotificationOpen`
     and by `PushNoteTest.kt`, so the three tables cannot drift.
     `client.yml` gains `fixtures/push-targets/**` in its path filters.
     The worker shows a notification only for a push it receives, and nothing
     subscribes before step 3.
     Done when: `scripts/test/web-sw.test.ts` keeps its app-shell cases and also
     covers a question, an answer elsewhere closing the notification, a refresh push,
     a pot target, a schedule target, a click with and without an open window, an
     unknown target, a malformed payload and a push for the session on screen; the
     shared fixture test passes in all three languages; the script of step 1 serves a
     second build in place of the first and sees one Reload start it, then delivers a
     payload with the DevTools
     `ServiceWorker.deliverPushMessage` command (a plain test message; the
     encryption is the Gateway's and `fake_push.rs` covers it) and sees the
     notification and its click routing.
     Changes: none to the API, node protocol or schema.
     Deletes: "It has no Web Push handlers" in client.md "Web build (M11)", and "there
     is no Web Push" and "no forced reload" in `docs/deploy/reverse-proxy.md`
     (rewritten).

3. **Web Push in the app.** The Gateway side exists; no Gateway change.
   - `apps/app/lib/src/platform/web_push.dart` (interface, stub, `package:web`
     implementation, fake): `status` (unsupported, blocked, off, on, failed);
     `enable()`, which must run inside the user's tap: ask
     `Notification.requestPermission`, wait for the worker that
     `flutter_bootstrap.js` registered (`serviceWorker.ready`, with a time limit), call
     `pushManager.subscribe({userVisibleOnly: true, applicationServerKey})` with the
     `publicKey` of `GET /api/push`, then `POST /api/push/subscriptions` with
     `{endpoint, keys, kind: "web", name}`; `disable()`, which unsubscribes in the
     browser and sends `DELETE /api/push/subscriptions`. "This browser" is the
     subscription ID the POST returned, kept in `shared_preferences` (`PrefKeys`).
   - `_forgetPush` in `connection/connection.dart` reaches the Android platform only.
     Where P80 clears a browser's saved answers (sign-out, another account), Web Push
     ends too: a browser must not keep notifying the account that left.
   - "This is a shared computer" (P80) and Web Push: owner answer 14.
   - Settings → Notifications on Web shows a Web Push group in place of the
     UnifiedPush group, with the existing per-target categories, quiet hours and
     digest (`PushApi.update`, `pushTargetsProvider`) and Send test
     (`PushApi.sendTest`). Words for: an unsupported browser, a blocked
     permission (the browser's settings are the only way back), a subscription the
     Gateway no longer has (`pushTargetGone`), and a subscription the browser
     dropped.
   - A new VAPID key invalidates every subscription. `vapid.json` is in the state
     snapshot, so an update that rolls back keeps it; extend one backup test of
     `crates/pirc-updater` to assert that a restore returns `vapid.json`.
   - Docs: `docs/deploy/gateway.md` and `reverse-proxy.md` say the Gateway needs
     outbound HTTPS to the browsers' push services, which are third parties
     (Google, Mozilla, Apple; P74: no relay); `PIRC_VAPID_SUBJECT` must be a
     `mailto:` or `https:` address, and Apple refuses a localhost subject.
     Done when: widget tests with the fake platform cover every state; the script of
     step 1 subscribes in headless Chrome where Chrome allows it, otherwise the Dart
     side is tested against the fake and the real subscription is Device acceptance
     W3; a `kind: "web"` subscription shows in Settings → Notifications as "this
     browser"; the endpoint rules the Gateway applies to `kind: "web"` are the ones
     `plans/security.md` recorded, re-read against the hosts real browsers use.
     Changes: none to the API (the routes exist and are not announced in
     `GET /api/capabilities`; the app checks `PushManager` and `GET /api/push`),
     node protocol or schema (`push_subscriptions.kind` already allows `web`).
     Deletes: the carried-over item "Real Web Push delivery
     remains unverified" (now Device acceptance W3).

4. **Web rules for message content (P34).** Make the Web build follow the rules of
   the other builds, and write them down once.
   - A relative URL in a message never resolves against the Gateway's origin. In
     `packages/pirc_render/lib/src/public_image_web.dart` refuse any URL that is
     not absolute `http(s)` or `data:`, and any URL whose origin is the page's own.
   - Remote images and media on Web: the CSP already stops the browser from
     loading other hosts, so a tap on the held placeholder
     (`remote_content_gate.dart`) shows nothing today. Build what the CSP comment in
     `apps/app/web/index.html` promises: the tap opens the address in a new tab
     with `noopener,noreferrer` (`WebPage.open`). Whether that, or no remote image
     at all, is the wanted behaviour is owner answer 2.
   - `audio` and `video` in messages stay a placeholder on Web and macOS; the
     Android player stays Android only.
   - The app never runs a document fetched from the Gateway's origin: no code path
     loads Gateway HTML into a frame, a view or `document.write`. A test lists the
     uses of `package:web` and `dart:js_interop` in `apps/app/lib` and `packages/`
     and fails on `iframe`, `srcdoc`, `document.write` or `innerHTML` outside the
     one file that step 5 adds.
     Done when: widget tests cover `![](/api/x)`, `![](//host/x.png)`,
     `![](https://<page origin>/x.png)`, a `data:` image and a remote image under the
     VM provider, and a `flutter test --platform chrome` test (run in `client.yml`)
     covers `public_image_web.dart`; the script of step 1 loads a message with a
     relative image against a real Gateway and sees no request to `/api/` for it.
     Changes: none to the API, node protocol or schema.
     Deletes: the comment in `public_image_web.dart` that says the rules "arrive with
     the Web cutover".

5. **Sandboxed frame for agent HTML on Web (P15).** First a short design check,
   recorded in the commit message: how the frame gets a policy of its own. A
   `srcdoc` or `blob:` frame inherits the page's CSP, so `script-src 'self'` would
   block the document's own scripts (assumption; verify in Chrome, Firefox and
   Safari). The proposal is a static `apps/app/web/sandbox.html`, loaded as
   `<iframe sandbox="allow-scripts">` with no `allow-same-origin`, so its origin is
   opaque. It has its own `<meta>` CSP (`default-src 'none'`, `img-src data: blob:`,
   inline script and style allowed, no `connect-src`) and receives the document by
   `postMessage`; the only thing it sends back is its height. `nix/module.nix` and
   the docs then need `frame-ancestors 'self'` for that one file and keep `'none'`
   for the rest. Network stays blocked, as P34 wants for macOS; whether the user can
   activate remote content is part of owner answer 1.
   - The app-shell worker answers page navigations with the cached `index.html` when
     the network fails. `sandbox.html` must never get that answer: the worker leaves
     it to the network (or lists it as a file of the build), with a test.
   - Code: one file, `apps/app/lib/src/web_document_frame.dart` (conditional import,
     stub elsewhere) using `HtmlElementView`. It is the only place that may use
     `iframe` (the test of step 4).
   - The entry point is owner answer 1. Until the owner answers, the frame is
     built and tested and nothing in the UI opens it, as M8 left script documents.
     Done when: the script of step 1 loads a document whose script tries
     `parent.document`, `localStorage`, `document.cookie`, `fetch('/api/capabilities')`,
     `top.location = ...` and a form post, and every attempt fails or is empty in
     headless Chrome; a widget test covers the host's sizing and message handling.
     Changes: none to the API, node protocol or schema.
     Deletes: nothing.

6. **Web-only screens and link parameters.** Check each against its test and add
   what is missing.
   - Management approval `/?nativeManagement=<id>` and pairing v2 approval
     `/?pair=<id>` exist (`apps/app/test/pairing_approval_test.dart`,
     `devices_test.dart`). Add an option to `startAdapter` that forwards the two
     pairing routes without identity, as the proxy rules of step 7 will. The script
     of step 1 then opens both pages against a real Gateway with the adapter as
     the browser identity and runs the whole v2 exchange: create a request without
     identity, read the view, approve, read the 6-digit code, claim it, and use the
     token on `GET /api/device`.
   - A pairing QR for v2 on the Devices page, Web only: the QR holds the Gateway
     address (the app already reads that, `connection_screens.dart`), and the panel
     tells the user to open the app, choose pairing, and approve in this browser.
     From step 17 on it is what replaces "Pair a new device". Owner answer 7.
   - PWA install: the manifest exists (`apps/app/web/manifest.json`); it locks
     `orientation` to `portrait-primary`; drop it (owner answer 7). The script checks that Chrome finds the page installable.
   - Update prompt: exists (`updates/update_banner.dart`); step 2 makes its Reload start
     the new build. Add a test that a new Gateway version offers it.
   - Link parameters: the router handles `open=`, `side=` and the notification
     locations. The query keys of the old Web client (`/?session=`) are not kept,
     because the worker of step 2 builds router locations; a test says `/` with an
     unknown query goes to the start tab.
     Done when: the v2 exchange passes in CI; widget tests and macOS goldens cover the
     QR panel (light, dark, both languages; UI gate).
     Changes: none to the API, node protocol or schema.
     Deletes: nothing.

   **Done (2026-12-23).** What the step found and how it was settled:
   - The approval links had only worked in widget tests. The built app uses `#/`
     routes and did not read the query of its address, so `/?pair=<id>` and
     `/?nativeManagement=<id>` showed the start tab. The router now takes them from
     the address, also after a reload for sign-in or a new build. A query value
     that cannot be decoded is dropped and the rest of the link works.
   - The panel is **Pair a phone** on the Web Devices page. Approval stays where the
     app opens it, in a signed-in browser: no API lists open requests, so the page
     that shows the QR cannot approve by itself.
   - The app takes the address from step 8 on; until then it needs
     `PIRC_PAIRING_V2`, so no release goes out between the two steps.
   - A new Gateway version is offered with a Reload when it no longer speaks this
     build's API (`426`) or when an urgent advisory covers the Web app. A newer
     Gateway with the same API and no advisory prompts nothing in an open page;
     About and updates says that not every part runs the same version, and the new
     build takes over once the old one's tabs are closed.

7. **Proxy rules for the two pairing routes without identity.** The Gateway is
   ready (`validate_anonymous`: trusted peer, proxy secret, `Host`, `Origin`, no
   `Authorization`). The proxies are not.
   - `nix/module.nix`: two locations without `auth_request`, for `POST
/api/pairing/requests` (exact) and `POST /api/pairing/requests/<id>/claim`
     (regex), with the identity header cleared, the proxy secret included, the same
     `Host` and `Origin` handling as `/api/`, `limit_except POST { deny all; }`,
     `client_max_body_size 4k` (the Gateway's limit) and `limit_req` per address
     (a proposal; the Gateway already caps open requests at 20, so a flood only
     delays pairing). The Gateway refuses a request that carries `Authorization`.
   - `docs/deploy/reverse-proxy.md`: the routes table gains two rows; the nginx and
     Traefik examples gain the rules (Traefik: a router above the forward-auth one
     for `Method(POST)` and the two paths, no middleware).
   - `docs/development/gateway-and-node.md` ("Pairing v2", its last rule) and the
     comment on `validate_anonymous` stop saying to keep the routes behind forward
     auth until M11.
   - `scripts/e2e/v2-proxy-config.mjs` (the static review of the module and the
     examples) learns the two rules.
     Done when: the NixOS module renders the locations (an evaluation test or the
     existing `nixos-browser.yml`); `v2-proxy-config.mjs` passes; the script of step 1
     sends a pairing request through the adapter with no identity, a claim with an
     identity header attached by mistake (ignored) and a claim with a bearer header
     (refused `401 bearer_not_allowed`).
     Changes: none to the API, node protocol or schema. It opens two Gateway routes to
     the private network without login on purpose; the owner approves the step before
     it is merged. M14's re-review already names pairing.
     Deletes: the "until the approval page is served (M11), keep them behind forward
     auth" sentences.

8. **Pairing v2 everywhere (v1 still works).**
   - Stage 2b of app-ui-f.md (first-run welcome and the one-primary-action pairing
     screen) landed on 2026-12-18 before this step, with the define still off
     (`02fdfce1`). This step moves that pairing screen onto v2: v2 is its primary
     action, the welcome and success feedback follow the v2 states, and the 2b
     tests and goldens are updated once. Owner answer 8 still holds for anything
     built after this step.
   - Remove the `PIRC_PAIRING_V2` define: delete `pairingV2EnabledProvider`
     (`connection/pairing.dart`) and make `PairingScreen` show v2 first. The v1
     link field and `pirc://pair` stay as a secondary path until step 17, with their
     tests. Workflows and docs that name the define lose it
     (`docs/deploy/troubleshooting.md`, "Pair with a browser").
   - macOS gets a browser opener: a `links` channel in `apps/app/macos/Runner`
     (`NSWorkspace.shared.open`) and `ChannelAppLinks` for `TargetPlatform.macOS`
     (`platform/links.dart`). Until then the approval address is shown to copy.
   - Test the v2 states in each host, with the fakes: Android (opens the browser,
     polls, takes the code) and macOS the same; Web has no pairing screen. The
     states are those of `pairing_v2.dart`: waiting, approved, wrong code with
     attempts left, denied, expired, 429, 409, unreachable, app too old, and a
     restart that drops an open request. Re-check that a v2 token rotates
     (`connection/rotation.dart`).
     Done when: `flutter test` for `apps/app` passes without the define; a widget test
     shows v2 on a fresh install; a test with a fake `AppLinks` covers the macOS
     opener; the Android Kotlin tests are unchanged.
     Changes: none to the API, node protocol or schema.
     Deletes: `PIRC_PAIRING_V2` and `pairingV2EnabledProvider`.

   **Done (2026-12-24).** How the step was settled:
   - The pairing screen keeps the 2b layout with v2 in the link's place: **Scan QR
     code** is primary and **Enter the address manually** opens the address and name
     fields inline; they are shown from the start without a scanner and once an
     address is there (scanned, or kept from an expired pairing), where
     **Continue** is primary. **Use a pairing link** leads to the v1 path.
   - A Mac is named "Mac" in its request. The macOS runner answers only
     `openBrowser` (and no initial link): it registers no URL scheme.
   - The quick start's nginx example has the two pairing locations and, so that a
     paired phone is not turned away, the device-token line of the reference.
   - Real phones and Macs are still to be tried (Device acceptance).

9. **Compose: the `web` service.** `docs/deploy/docker.md` and updates.md step 5c
   name it: Flutter served by nginx, behind the user's proxy.
   - `deploy/docker/Containerfile` gets a `web` target: an nginx image pinned by
     digest, the bundle copied in, a non-root user, a read-only root, the response
     headers and `no-cache` rules of `nix/module.nix` in
     `deploy/docker/web.nginx.conf`, and no `etag` or `if_modified_since` (the files
     of one image share a modification time). The bundle is the one Release CI
     already builds once (`release-web` artifact, `native` job of `release.yml`);
     `docker.yml` builds it with the pinned Flutter SDK, as `client.yml` does.
   - `compose.yaml`: service `web`, `read_only`, `cap_drop: [ALL]`,
     `no-new-privileges`, published on `127.0.0.1:8788` (a proposal; the proxy sends
     `/` there and `/api/` and `/node/` to 8787), image `${PIRC_WEB_IMAGE}`.
   - `pirc-images.env.example` and `crates/pirc-updater/src/images.rs` (`Images`)
     gain `PIRC_WEB_IMAGE`. The Compose plan's recreate list, preflight, rollback and
     `pirc-images.env.previous` include it. The service holds no state, so backups
     ignore it.
   - Release CI builds and pushes `pirc-web` with the other images (P67), and
     `pirc-release.json` lists it (`images`; P47 requires its digest): the loops
     over `gateway node updater` in `release.yml` and `docker.yml` gain `web`.
   - `docs/deploy/docker.md`: the services table, the proxy example (nginx and
     Traefik routes for `/`, `/api/`, `/node/connect` and the two pairing routes of
     step 7), and the stale sentences ("Not yet part of this install: the Web app",
     "The Web app cannot approve an update yet").
     Done when: `docker.yml` builds the `web` image and `deploy/docker/smoke.sh`
     checks it (the entry files carry the headers and `no-cache`, `sw.js` is served, a
     missing file falls back to `index.html`, the container runs as non-root with a
     read-only root); the updater's unit tests cover a four-image install, a plan
     that updates it and a rollback that returns it.
     Changes: no `API_VERSION`, `NODE_PROTOCOL_VERSION` or schema change. It changes
     the updater's Compose handling and adds an image to `pirc-release.json`, so the
     owner approves it first (owner answer 10). An updater built before this step
     cannot update an install that has the service; that touches only development
     installs (P24 starts at 0.11.0).
     Deletes: nothing.

   **Done (2026-12-24).** How the step was settled:
   - The image holds nginx (`nginx:1.30.9-alpine-slim`, by digest), the bundle and
     `web.nginx.conf`. It runs as user 10001 with a read-only root, no
     capabilities and only `/tmp` writable, on a network of its own, and passes no
     request on. `v2-proxy-config.mjs` compares its locations, headers and caching
     with `nix/module.nix`, and `smoke.sh` asks the running container for them.
   - An install without the service (no `PIRC_WEB_IMAGE`) is updated as before:
     the updater never adds a service, and leaves a `web` service of the owner's own
     alone. Its updater can so move to a release with the image first; the owner
     then adds the service by hand (docker.md).
   - An install with the service is refused a release that lists no `pirc-web`,
     and `web` runs the same version as `gateway` and `chat`. The updater also
     refuses, changing nothing: an image file and a `compose.yaml` that disagree on
     the service; a plan prepared before the service was added or removed; and a
     rollback to a `pirc-images.env.previous` with no Web image.
   - `web` is recreated last. A service that does not stay up, or an interrupted
     run, returns every image; only `gateway` and `chat` have state to restore.
   - `docker.yml` builds the bundle in a job of its own; in `release.yml` the images
     job takes the bundle the `native` job built. The first push of `pirc-web`
     creates a private package, which the owner makes public
     (`docs/development/releasing.md`).

10. **Compose acceptance in CI.** Extend `deploy/docker/compose-test.sh` and
    `docker.yml`: the `web` service answers through its published port with the
    headers; the test, acting as the proxy, runs a v2 pairing (create without
    identity, approve with the identity header, claim) and uses the token; the
    updates between the two builds (`next-build.py`) recreate `web` too and keep it
    healthy, and a failing build puts the previous image back;
    `crates/pirc-conformance/tests/compose_update.rs` checks the four images in
    `pirc-images.env` after each case.
    Done when: `docker.yml` passes on `main` with all existing checks and the new
    ones. The owner's check on a real Linux host is Device acceptance C1 to C3.
    Changes: none to the API, node protocol or schema.
    Deletes: nothing.

    **Done (2026-12-24).** How the step was settled:
    - `compose-test.sh` asks the running `web` service through `127.0.0.1:8788`
      (the checks of `smoke-web.mjs`) and runs a v2 pairing as the proxy: create
      and claim without an identity, approve with the identity header, use the
      device token, and `401` for the other routes without one. `docker.yml`
      itself needed no change.
    - A release whose `web` service does not start, and an updater killed while
      `web` settles, both put the previous Web image back after the container was
      replaced. Every update and rollback serves the app again, and
      `compose_update.rs` checks the four images of `pirc-images.env`. An install
      without the service is updated end to end, and gets the service again.
    - The log checks read a command's output whole before matching it: `grep -q`
      under `pipefail` could fail a check whose line was there.
    - CI showed it on the branch: `docker.yml` run 51510865029 passed all existing
      checks and the new ones. Its Compose install step took 12 min 37 s, against
      11 min 45 s in the last run on `main` before it; the whole run took 29 min
      34 s, against 30 min 34 s. It runs again on `main` after the merge.

11. **macOS build in CI and runtime fixes.**
    - `client.yml` gets a `macos` job on `macos-15`: the pinned Flutter checkout,
      `flutter pub get --enforce-lockfile`, `flutter analyze`, `flutter test`,
      `flutter build macos --release`, and the `.app` uploaded as an artifact.
      Pin the plugins' native build inputs: commit the `Podfile` and `Podfile.lock`
      (or the Swift Package `Package.resolved`) that the first build creates, as
      Gradle's `verification-metadata.xml` pins Android.
    - Prove on a Release build that is ad-hoc signed and quarantined, which is how
      the owner will run it, that the device token is saved and read after a
      restart. `Release.entitlements` holds `keychain-access-groups` as an empty
      array; with ad-hoc signing macOS may refuse an app that holds it, or
      `flutter_secure_storage`'s data-protection keychain may fail (assumption, not
      measured). If either happens, use the file-based login keychain
      (`useDataProtectionKeyChain: false` in the macOS options of `SecureSecretStore`,
      `connection/storage.dart`), drop the entitlement, and record what was
      measured.
    - Entitlements: add `com.apple.security.files.user-selected.read-write` if the
      save panel needs it (`file_selector` save in `platform/files.dart`; the export
      item in polish.md names a macOS save panel); keep `network.client` only (no
      `network.server` in Release).
    - Rendering: tiers 1 and 2 through `pirc_render` with the checked image
      provider (`public_image_io.dart`). Script-bearing HTML is shown statically
      with a note that it holds scripts (P34): use
      `HtmlDocumentContent.hasScripts`, a string in both ARB files, goldens at the
      four widths. Android and Web show the note too (owner answer 1).
    - `apps/app/README.md` says how to build and run macOS.
      Done when: the `macos` job is green and uploads the app; the Keychain
      measurement is in the commit message; a widget test shows the note on a message
      with a script; the owner starts the app from the CI artifact (Device
      acceptance M1).
      Changes: none to the API, node protocol or schema.
      Deletes: "CI does not build macOS" (M5 step 1); the comments "macOS and Web keep
      the plain host until M11" in `apps/app/lib/src/document_host*.dart`.

    **Done (2026-12-24).** How the step was settled:
    - Already there: tiers 1 and 2 ran on macOS through `pirc_render` and its
      `dart:io` image provider, and the old "plain host until M11" comments had gone
      with earlier steps. The note about scripts existed on no platform.
    - The note stands above a finished message and above a text result whose HTML
      holds a script element (`NativeMarkdown.holdsScripts`, which uses
      `HtmlDocumentContent.hasScripts`). Code blocks are not HTML. Event handler
      attributes without a script element get no note.
    - No `Podfile` and no `Package.resolved` exists to commit: the macOS plugins are
      Swift packages inside their pub packages and have no remote dependency, so
      `pubspec.lock` with `flutter pub get --enforce-lockfile` pins them.
    - Keychain, measured on a `macos-15` runner (macOS 15.8, Xcode 26.0.1) with an
      ad-hoc signed Release build. The data-protection keychain reads nothing and
      refuses to write or delete (`-34018`, missing entitlement), and with the empty
      `keychain-access-groups` the app is killed at launch. So the token is in the
      login keychain, and the entitlement is gone. A quarantined and approved build
      saves it, reads it after a restart, replaces and removes it;
      `tool/macos_keychain_proof.sh` checks this on every run. Another build, which
      is what an update is, gets the keychain password prompt when it reads the
      item (`apps/app/README.md`).
    - No `user-selected.read-write`: nothing opens a save panel on macOS yet. The
      export item in polish.md adds it with its panel.
    - The release carries only the entitlements of `Release.entitlements`, checked
      by `tool/check_macos_app.sh`, and is arm64 only.
    - The build needs Xcode 26 (`connectivity_plus` uses a macOS 26 SDK symbol), so
      the job selects it; step 13's release build needs the same.
    - The job took 25 to 31 minutes, 16 to 21 of them the app's tests.
    - CI cannot show Gatekeeper's first-open refusal or answer a keychain prompt:
      both stay with M1 and M2.

12. **Notifications while the macOS app runs.** There is no push on macOS (P34).
    - A `notifications` channel in `apps/app/macos/Runner` over
      `UNUserNotificationCenter` (permission asked on the user's tap, show, click),
      with `NotificationsPlatform` (`platform/notifications.dart`) chosen for
      `TargetPlatform.macOS`, and a fake.
    - While the app runs and its window is not focused, a new item that needs the
      user (a question, an approval, a missed schedule run) shows a notification.
      The app learns of it from the hints socket and the lists it already reads
      (`notifications_changed`, `approvals_changed`, the questions of sessions).
      Which events, and what Settings → Notifications offers on macOS (the Gateway's
      per-target preferences need a push target that macOS lacks), is open
      owner answer 5.
    - A click opens the location of `NotificationOpen` (the table of step 2).
      Done when: widget tests with the fake channel cover permission denied, granted,
      window focused (no notification), a question, an approval and a click; the
      owner's check M3 passes.
      Changes: none to the API, node protocol or schema.
      Deletes: nothing.

    **Done (2026-12-24).** How the step was settled:
    - The events are the Gateway's "needs you" pushes that have a list to read, and
      missed schedule runs (owner answer 5): questions of waiting sessions, pending
      model and effect approvals, pending budget requests, handovers a pot proposed,
      and a schedule whose last run was missed. The words are those of the push.
      Each category has a switch stored on the Mac; the Gateway's per-target
      preferences are not used there, and the page still lists the push targets as
      other devices.
    - What the first answer of the Gateway holds does not notify, and an item
      notifies once, also across a reconnect. A notification is taken back when its
      item no longer waits. Nothing notifies while the window is in front.
    - The Gateway's own confirmations (schedule, calendar and memory proposals) were
      left out at first, because no list held them across sessions. The owner
      approved an additive one (2026-12-24): `GET /api/pending-proposals`,
      `features.pendingProposals` and the `proposals` hint kind, with `API_VERSION`,
      the node protocol and the schema unchanged. They notify as questions, and one
      also seen in a waiting session is one item.
    - Not covered, because no list read here holds them: a pot blocked by its budget,
      and a missed run that a later run of its schedule followed before the list was
      read.
    - A question that opens or closes in a session that already waits changes nothing in
      the session list, so the Gateway sends `sessions_changed` for it as well.
    - No entitlement was added: `UNUserNotificationCenter` needs none. The CI probe of
      step 11 also asks the packed app for the permission state, with no prompt.
    - A failed read of the device token (a refused keychain prompt) now shows a page
      with Try again instead of the loading page, on macOS and Android.

13. **macOS release asset and the unsigned-app instructions.** The 0.11.0 app is
    ad-hoc signed, not Developer ID signed and not notarized (P74).
    - `scripts/package-release.ts` or the `native` job of `release.yml` builds the
      app from the tagged commit (`flutter build macos --release`) and zips it with
      `ditto -c -k --keepParent` as `pirc-app-v<version>-macos-arm64.zip` (a zip
      made this way keeps the bundle's signature and symlinks). The smoke test
      checks that the unpacked app's `Info.plist` version equals the release version
      and that `codesign --verify` passes for the ad-hoc signature.
      `assetPlatform()` in `scripts/release-files.ts` returns `macos-app` for it, a
      platform string unlike the CLI archive's `macos-arm64`, so the native updater
      never picks it. `pirc-release.json` and `SHA256SUMS` list it, and the
      re-download check of `verify-draft` covers it. Check `release-notices.ts` adds
      the app's notices. arm64 and a zip only, no Intel and no `.dmg` (owner
      answer 6).
    - Without Apple's signature, integrity rests on what P28 gives every asset: the
      immutable release, its attestation and `SHA256SUMS`. A new page,
      `docs/deploy/macos-app.md`, and a line in `README.md` say so and give the
      owner's way in. The text below is an assumption about macOS 15, to confirm on
      the owner's version: the downloaded file carries a quarantine mark, so the
      first start is refused ("Apple could not verify ..."); open System Settings →
      Privacy & Security, scroll to the message about `pirc` and choose Open Anyway
      (right-click → Open no longer offers this); or remove the mark with
      `xattr -dr com.apple.quarantine /Applications/pirc.app`. A file fetched with
      `gh release download` or `curl` has no mark. Verify the download first, as
      `docs/development/releasing.md` describes for assets.
    - The app has no in-app update on macOS (`updates/app_update_tile.dart`): About
      shows the new version and the release link, and the user downloads again.
    - `docs/development/releasing.md` ("Native macOS archive") gains the app asset
      and the rule that it is unsigned.
      Done when: a Release CI run for a `v0.11.0-dev.N` tag (the owner's, step 15)
      lists the asset in `pirc-release.json` and `verify-draft` passes; the owner opens
      the downloaded zip by the documented way (Device acceptance M1).
      Changes: no `API_VERSION`, `NODE_PROTOCOL_VERSION` or schema change. A new asset
      platform string appears in `pirc-release.json`. The Rust and Dart release
      parsers read the platform as free text, so there is no format change; check that
      the shared fixtures in `fixtures/release-info` still pass.
      Deletes: the carried-over item "macOS builds are unsigned and not notarized".

    **Built (2026-12-24); not yet proven by a release.** No tag was made: the owner holds
    releases. How it was settled:
    - `scripts/package-macos-app.ts` builds, zips and checks the app, and both the
      release's native job and the Client workflow's `macos` job run it, with the same
      Flutter and Xcode. The build is a clean one: an incremental build can leave the
      app's signature broken. The zip holds no extended attributes
      (`--norsrc --noextattr`), so no extractor puts `._` files into the signed bundle.
    - Version: Flutter drops the stage from `--build-name` on macOS, so
      `macos/Runner/Configs/Version.xcconfig`, written by `version:bump` and checked by
      `checkVersions`, gives `CFBundleShortVersionString` (`MAJOR.MINOR.PATCH`) and
      `PircVersion` (the release version in full). `CFBundleVersion` stays the build
      number of `pubspec.yaml`. The About page shows the full version, as before.
    - About on macOS names a newer release that has the app for the Gateway's API
      version and opens its page, also when the Gateway already runs it and so offers
      itself nothing.
    - The licence page gained the KaTeX font and Lucide icon notices; the package check
      requires the notices of the engine and of every macOS plugin.
    - Every release now needs the Client workflow green on its commit, with or without
      the APK.
    - The app needs macOS 13 or later (the owner, 2026-12-24), as the bundled
      `objective_c.framework` does. The package check fails if a program in the app
      needs a newer macOS than the app declares.
    - Open: a `v0.11.0-dev.N` tag (the owner's, step 15) with `verify-draft` passing,
      and M1. The words of `docs/deploy/macos-app.md` about Gatekeeper (the refusal,
      Open Anyway and its hour, no right-click way on macOS 15) come from Apple's
      documentation, and those about the keychain prompt's buttons from macOS's usual
      dialog: M1 and M2 are to confirm both on a Mac.

14. **Web performance acceptance.** A separate pass already works on keyboard and
    Markdown rebuilds and on the 105 Chinese fallback font families on Web
    (`apps/app/lib/src/web_cjk_fonts.dart`). M11 does not repeat that work; it
    accepts the result on the final bundle.
    - Method: the release bundle (`tool/build_web.sh`) behind the proxy, in the
      owner's phone browser through Chrome remote debugging, and in a desktop
      browser for comparison. Record, for the Chinese and the English UI, on a cold
      and a warm start: the time to the first usable screen; frame times from the
      DevTools Performance panel (p50, p95 and the count over 33 ms) while scrolling
      a long conversation with code and tables, while a reply streams, while the
      keyboard opens and closes with a draft, and while the language switches; and
      the bytes transferred.
    - Targets: the Android profile check in [app-ui-f.md](app-ui-f.md) (a 60 frames
      per second target). The pass line for Web is owner answer 11; no number
      here is one the owner chose.
    - If issues remain: record each, with its trace, in [polish.md](polish.md) item
      4 (M13 reliability) with a rerun, and run a spike on the options the engine
      offers, without changing the renderer in M11: the WebAssembly build
      (`flutter build web --wasm`, which needs the `Cross-Origin-Opener-Policy` and
      `Cross-Origin-Embedder-Policy` headers for threads), fewer font families, and
      a smaller first load by pruning the unused `canvaskit/` variants.
      Done when: the measurements are in the commit message of this step (device,
      browser and version, bundle version, the numbers) and the owner has answered
      "accepted" or "carry to M13" for each issue.
      Changes: none to the API, node protocol or schema.
      Deletes: nothing.

    **Closed (2026-12-24, the owner), without a measurement on a phone.** The owner uses
    the Web app on their phone and accepts how it performs. Answer 11 no longer holds
    0.11.0 back: what the Mac measurements found is in [polish.md](polish.md), Step 4,
    items 7 to 12, for M13.
    - Built: `scripts/e2e/web-perf.mjs` with a desktop, an emulated and an Android
      target ([scripts/e2e/README.md](../scripts/e2e/README.md), "Web performance",
      has the method and the owner's steps). The Android target has not run on a
      phone.
    - Fixed: the pot and group composer measured the draft without the theme's
      fallback families, which cost one frame of about 120 ms while typing.
    - Conditions: Mac16,12 (Apple M4, 32 GB), macOS 15.7.7, headless Chrome
      159.0.8154.113 drawing on the GPU at 60 Hz, bundle `0.11.0-dev.2` of commit
      `17c57e72d`, servers on the same machine, 3 passes per language, 44 messages.
      "Emulated" is a 384x760 touch viewport with the CPU slowed 4 times and the
      keyboard imitated by a shorter viewport: it is not a phone. Other programs
      used 2.2 to 2.5 cores during the desktop passes (macOS media analysis) and
      0.1 to 1 core during the emulated ones. The desktop passes ran before the
      script's fixes for the phone layout, which do not change what they measure.
    - Start of the Chinese UI, first frame / first usable: desktop cold 0.74 / 1.49 s,
      warm 0.19 / 0.79 s; emulated cold 1.83 / 4.86 s, warm 0.52 / 2.96 s. A cold
      start transfers 22.1 MB, of which 12.8 MB is the service worker's copy made
      after the first frame; a warm start 1.2 MB.
    - Frames of the Chinese UI in ms, as mean/max. "Work" is the main thread's time
      for a frame, "interval" the time between frames. Means are the median pass,
      maxima the worst of all passes.

      | Scenario              | Desktop work | Desktop interval | Emulated work | Emulated interval |
      | --------------------- | ------------ | ---------------- | ------------- | ----------------- |
      | Work scrolling        | 4.6/18       | 16.7/17          | 7.8/89        | 17.6/83           |
      | Work typing           | 9.6/18       | 16.8/33          | 9.8/25        | 16.7/17           |
      | Work keyboard         | none         | none             | 10.9/93       | 17.7/83           |
      | Reply streams         | 4.8/29       | 16.7/33          | 10.4/71       | 17.6/67           |
      | Typing new characters | 22.4/122     | 20.4/117         | 99.2/500      | 51.9/600          |
      | Thread scrolling      | 4.4/14       | 16.7/17          | 4.0/26        | 16.7/17           |
      | Thread typing         | 7.0/17       | 16.7/33          | 7.0/12        | 16.7/17           |
      | Thread keyboard       | none         | none             | 10.7/111      | 18.0/100          |
      | Language switch       | 6.0/41       | 16.7/33          | 17.3/120      | 17.9/117          |

    - Pass line read as work (mean at most 16 ms, no task over 50 ms): desktop passes
      all but typing new characters; emulated passes only Work typing, thread
      scrolling and thread typing. Read as interval, nothing passes on a 60 Hz
      screen: the mean of a perfect run is 16.7 ms. Phone: not measured.
    - **Carried to M13 (jank while typing).** A browser set to Traditional
      Chinese loads only the UI's font slices. The first character from another
      slice makes the engine fetch it, register every font again and lay all text
      out: one frame of 116 to 126 ms on the desktop, up to 535 ms slowed 4 times.
      Spikes, none committed (desktop, 3 runs each):
      - loading every slice at start: no slow frame while typing, but 85 to 101 long
        tasks (about 10 s in total) in the first 21 s, and about 53 s of long tasks
        in the first minute when slowed 4 times. Not usable;
      - `flutter build web --wasm`: first frame 0.21 s instead of 0.58 s, no long
        task while typing, and two of 51 to 56 ms when slowed 4 times, with or
        without the `Cross-Origin-Opener-Policy` and `Cross-Origin-Embedder-Policy`
        headers. It is not ready to ship as built: the service worker's list has no
        `main.dart.wasm` or Skwasm files, and no Web check has run on such a build;
      - fewer font families (needs merged font files) and pruning `canvaskit/` (a
        browser downloads one variant) were not tried.
    - **Carried to M13 (keyboard and scrolling).** A frame at a keyboard
      open or close is the rebuild and layout of the visible messages: about 30 ms
      of script in the thread unthrottled, and up to 93 ms (session) and 111 ms
      (thread) slowed 4 times. A CPU profile of the thread shows no single slow
      function of the app's own. The first frames of a scroll reach 89 ms slowed
      4 times.

15. **Pre-release `0.11.0-alpha.1` for device tests (owner).** The owner decided on
    2026-12-24: one pre-release, `0.11.0-alpha.1`, instead of dev.3 and dev.4 below, once
    their open fixes are in and they ask for it. They test the items of step 16 they
    choose, and step 17 follows. D1, D2, D4 and D5 need a second release: the app
    updates itself only from `0.11.0-alpha.1` on, so they wait for the pre-release after
    it and do not hold step 17. The plan before that decision follows.
    **Done (2026-12-26).** `v0.11.0-alpha.1` is published as a pre-release (tag on
    `abed46b1a`) and is in the release index (`2c159a18d`). D1, D2, D4 and D5 are in
    [Carried-over items](#carried-over-items). D3,
    read on 2026-12-26: an update is caught up 10 and 13 days after the commit
    (`a_node_that_was_away_is_caught_up_for_fourteen_days_after_the_commit_and_then_lapsed`)
    and has lapsed after 15
    (`a_node_away_for_more_than_fourteen_days_is_refused_without_a_new_approval`). What
    is left of it is in the same list.
    Moved here from M10 (2026-12-18). The owner publishes them with
    [releasing.md](../docs/development/releasing.md); an agent prepares the version
    bump and changelog commits when asked and never tags. dev.3 carries steps 1 to 14,
    so one pair of releases tests everything. dev.4 must differ from dev.3 in the
    app, the Gateway and the node (a version change is enough) and keep `apiVersion`
    (P71). Each check names what it proves. - **D1 The Android in-app update, dev.3 to dev.4 (P70).** Install the dev.3 APK
    from its GitHub release and pair it. Publish dev.4 and add it to the index.
    Choose **Settings → About and updates → Update the app**. Proves: the
    Gateway's `GET /api/updates` offers the app target; the app downloads from the
    release and checks size and SHA-256 against `pirc-release.json`; the package
    installer accepts the update over the existing install (same signing
    certificate and package); the pairing, the token and the drafts survive.
    Record: phone model and Android version, the versions before and after, the
    screens (offer, download, Android's confirmation), the time taken, and the
    failure paths if tried (airplane mode during the download, "Install unknown
    apps" off, cancelling Android's prompt). - **D2 Participants across two hosts (P66, P73).** A Gateway host and a second
    node host with its own updater (`pirc-updater native participate`, same-user
    mode), both on dev.3. Approve the update to dev.4 in the app. Proves: the node
    host's participant takes the plan (preflight, backup, swap, health), the plan
    commits on both hosts, and About shows the node at dev.4 with no
    `manualUpdate`. Then repeat with the node host's updater stopped during the
    plan: the node is left out, shown as updated by hand, and caught up when the
    updater returns inside the window. Record: both hosts' `pirc-updater
--version` and `native status`, the plan journal lines, and `participant` and
    `manualUpdate` in `GET /api/updates` before and after. - **D3 The 14-day window, reasoned and not waited (P73).** Read
    `crates/pirc-updater/src/cross/tests.rs` and
    `crates/pirc-conformance/tests/participants.rs`. Confirm that a time before, at
    and after 14 days from the plan's commit is tested with an injected clock (add
    the case if one is missing), that a lapsed node is shown as updated by hand,
    and that the next approved plan takes it along from any release. Record the
    test names. Proves the rule without a 14-day wait. - **D4 The node host's updater updates itself after a cross-host plan.** After
    D2, on the node host, the same-user updater starts its transient job from the
    new release and keeps the new updater when it answers within 60 seconds
    (`docs/deploy/upgrades.md`, "The updater itself"). Proves the case the CI
    harness does not run: the node host's own service manager restarting the
    updater after a plan that started on another host. Do it on the host kind CI
    lacks (a launchd node host, owner answer 13), then on Linux with
    `systemd --user`. Record: the updater binary's version and path before and
    after, the service manager's log lines, and what happens when the new updater
    is made to fail (the previous one runs again). - **D5 Compose with real releases (optional, the owner's call).** Install dev.3
    on a Linux host from the documented files and update to dev.4 from the app,
    approving in the Web app. This is the first update between published
    releases; the old outline left it for after 0.11.0.
    Done when: the owner has recorded each check as passed, failed (with what
    failed) or not run, and each failure has a fix commit or an entry in the plan.
    Changes: none; the releases carry the changes of the steps above.
    Deletes: "device checks of dev.3/dev.4 in M11" in the status table.

16. **Device acceptance (owner).** The list below. An agent prepares the build, the
    install files and a record sheet, in a working note `plans/m11-acceptance.md`
    (moved to `plans/archive/` when step 17 closes the milestone, as M8's was). The
    owner runs each item and writes pass, fail or not run, with the device and
    version.

    **Result (2026-12-26).** The owner paired their phone with `0.11.0-alpha.1`
    through the browser (W1, the normal path) and accepted it; no record sheet was
    written. The other items have no record: they were not reported as failed, and
    they are in [Carried-over items](#carried-over-items).

    _Web_
    - **W1 Web pairing from the phone.** A fresh Android install of dev.3 or later:
      enter the Gateway address, the browser opens the approval page, approve in a
      desktop browser, type the 6-digit code, and the phone is paired. Also deny,
      let a request expire, and type a wrong code five times. Record: browsers,
      timings, each end state.
    - **W2 Management approval in a browser.** The phone asks for access
      (`devices:read`, and `devices:pair` while step 17 is not done); approve at
      `/?nativeManagement=`. Record: the capabilities shown and the result.
    - **W3 Web Push delivery.** In desktop Chrome and Chrome on Android (and Firefox
      or Safari on macOS if the owner wants them): turn it on, Send test, then a
      real question with the tab closed. The click opens the question's check page;
      answering on the phone closes the browser's notification. Check levels and
      quiet hours. Record: browser versions, the delay, what the notification said
      (in the app's language, owner answer 3), the push service host shown in Settings.
    - **W4 The same question on Web and on the phone at once** (moved from M8).
      Record who wins and what each side shows.
    - **W5 Browser acceptance of the approval-mode picker and its warning, and of
      deleting a work item while its Node disconnects** (carried over; the old text
      says "project deletion", the app's counterpart is deleting a session; the
      owner confirms). Record the screens.
    - **W6 Web performance** is the record of step 14.
    - **W7 The iPhone items** of the carried-over list (installed-PWA Web Push on a
      real iPhone, Safari keyboard and safe areas): owner answer 12.

    _Compose_
    - **C1** A fresh install on a Linux host that follows `docs/deploy/docker.md`
      to the letter, with the owner's real proxy and identity provider. Record each
      place the guide was wrong or unclear.
    - **C2** Phone pairing through that proxy (needs step 7's rules): the two
      routes work without login and every other `/api/` route still asks for it.
    - **C3** The real browser approval of a bound `updates:apply` grant (P48): from
      the phone choose Approve in a browser, open the address, check the kind, the
      summary and the first 16 characters of the digest, and approve; the app claims
      the grant once and the update goes on; a second use of the same grant is
      refused. Proves what M10B left to M11.

    _macOS_
    - **M1** Download the zip from the dev.3 release, open it by the documented way,
      and note how many steps the owner needed on their macOS version.
    - **M2** Pair with v2, restart the app, and confirm it is still paired (the
      Keychain) and that the token is in no plain file.
    - **M3** Notifications while the app runs (step 12): permission, a question
      while the window is in the background, the click.
    - **M4** The Dock icon switches between light and dark with the app's
      appearance and with the setting in General (`MainFlutterWindow.swift`,
      `559250b0`, added 2026-12-18), also when the system appearance changes while
      the app runs. Record which icon shows at launch (the bundle icon, by design:
      the Dock shows it again after a launch).
    - **M5** Tiers 1 and 2 in a long conversation; a message with a script shows the
      static page and the note; the save and open panels.

17. **Delete pairing v1 and close.** Last, after W1, W2, M2 and C2 are recorded as
    passed on a build with steps 7 and 8 (v2 accepted on Web and on the phone,
    P74). Until then v1 keeps working.
    **Done (2026-12-26).** The owner accepted pairing v2 on their phone and asked for
    v1 to go; W2, M2 and C2 had no record at that time. No `API_VERSION`,
    `NODE_PROTOCOL_VERSION` or schema change. The fresh pairing on a build without v1
    comes with the next pre-release.
    - Gateway: remove `POST /api/devices` (`pair_device` in
      `crates/pirc-gateway/src/features.rs`) and `ManagementCapability::DevicesPair`
      (`management.rs` and its route mapping; the pairing terms of the grant view
      stay for v2). `GET /api/devices` and `DELETE /api/devices/{id}` stay. Tests
      that make device tokens through `POST /api/devices`
      (`crates/pirc-conformance/src/client.rs`, `tests/devices.rs` and the others
      that call it) move to a helper that runs the v2 exchange as the fixture
      identity. The affected snapshots (`devices__device_token_lifecycle`,
      `devices__revocation_pending_until_the_node_answers`, `http__http_edges`) are
      recorded from Linux CI logs only.
    - App: delete `PairingLink`, `PairLinkInbox`, `PairingController` and the link
      field of `PairingScreen`; the Devices page's "Pair a new device" dialog and
      `DevicesApi.pair`, on Web and native; the `devices:pair` entries of
      `ManagementApi`; the `pirc://pair` intent filter in `AndroidManifest.xml` and
      the pairing-link parsing in `LinksChannel.kt` (the channel keeps
      `openBrowser`); the scanner accepts the Gateway-address QR only; the v1
      strings of both ARB files. The Web Devices page shows the panel of step 6.
    - Docs: `gateway-and-node.md` "Device tokens", `reverse-proxy.md` "Device
      tokens", `docs/architecture/native-management.md`, and the CHANGELOG (a link
      from an older build no longer pairs).
    - Close the milestone: update the status table, move the working note of step 16
      to `plans/archive/`, update client.md "Web build (M11)" and the carried-over
      list.
      Done when: `rg -n 'pirc://pair|POST /api/devices|devices:pair'` finds only history
      (CHANGELOG, `docs/development/historical-records.md`); `flutter analyze` and the
      default suites pass for the workspace; the Kotlin unit tests pass; the Gateway
      suites and the Linux conformance pass with the re-recorded snapshots; the owner
      pairs one fresh phone on the final build with v2 only and confirms that the Web
      Devices page lists and revokes but offers no v1 link.
      Changes: removes a Gateway route and a management capability that an older app
      can still ask for. The owner decides on `API_VERSION` (P71): the proposal is no
      bump, because an older app loses only "Pair a new device" and the capability list
      the Gateway announces stops offering it; the other choice is a bump, after which
      older apps get `426` naming this release (owner answer 9). No
      `NODE_PROTOCOL_VERSION` or schema change.
      Deletes: v1, as listed above.

### Changes that need the owner first

| Step | Change                                                                                               | `API_VERSION`       | `NODE_PROTOCOL_VERSION` | DB schema |
| ---- | ---------------------------------------------------------------------------------------------------- | ------------------- | ----------------------- | --------- |
| 7    | Opens two Gateway routes to the private network without login (a proxy change; the routes exist)     | no                  | no                      | no        |
| 9    | A fourth image (`pirc-web`) in `pirc-images.env`, the updater's Compose plan and `pirc-release.json` | no                  | no                      | no        |
| 13   | A new asset platform string, `macos-app`, in `pirc-release.json`                                     | no                  | no                      | no        |
| 17   | Removes `POST /api/devices` and the `devices:pair` capability; conformance snapshots re-recorded     | no (owner answer 9) | no                      | no        |

Steps 2 to 6, 8 and 12 add no Gateway change. Web Push needs none: the routes, the
keys and `kind: "web"` exist.

### Owner answers (2026-12-18, P75)

The owner took every proposal below. "Owner answer N" in the steps refers to this
list.

1. **Script documents.** No entry point in 0.11.0: every platform keeps showing
   script-bearing HTML statically. Step 5 builds and tests the Web frame without an
   entry point. The frame never gets network. Android, Web and macOS all show the
   "holds scripts" note.
2. **Remote images and media on Web.** A tap on a held remote image opens its
   address in a new tab (`noopener,noreferrer`). Web can open a remote media
   address the same way. On macOS the media placeholder has no action.
3. **Language of Web notifications.** The worker carries a small Traditional
   Chinese table for the `text: {key, args}` words, and the page tells the worker
   the app's language; English stays the fallback for a key the table lacks.
4. **Offline start on Web.** The app shell and the saved answers of the last visit (P80; plans/client.md, "Cached first paint and the app shell").
5. **Notifications on macOS.** Needs-you items and missed schedule runs, with a
   local on/off per category in Settings → Notifications on macOS.
6. **macOS distribution.** A zip, arm64 only, the app named `pirc.app`.
7. **Web Devices page and the manifest.** A QR of the Gateway address with three
   lines of instructions replaces "Pair a new device"; `orientation:
portrait-primary` is dropped from `manifest.json`.
8. **Order with first-run onboarding.** Step 8 (v2 always on, v1 still reachable)
   lands before stage 2b of app-ui-f.md, and 2b builds on v2. v1 is deleted in step 17.
9. **`API_VERSION` for step 17.** No bump: 0.11.0 is not released and only the
   owner runs older apps.
10. **The `pirc-web` image.** A separate nginx image on `127.0.0.1:8788` and a
    fourth image in the updater; the Gateway still serves no Web client.
11. **Web performance pass line.** On a phone browser with the Chinese UI, in a
    conversation of 40 or more messages: opening and closing the keyboard and
    scrolling average at most 16 ms per frame, with no frame over 50 ms. Jank while
    typing or with the keyboard blocks 0.11.0; anything else that remains goes to
    M13.
12. **iPhone items.** They stay as best-effort Web checks on the owner's iPhone
    (iOS 18, Safari): recorded, fixed when cheap, never blocking 0.11.0. There is
    still no iOS app.
13. **Hosts and browsers.** The owner has an iPhone (iOS 18), Macs on macOS 15 and
    macOS 26, Windows 11, Debian 13 and Ubuntu.
    - D2 runs the Gateway on Debian 13 and a node host on a Mac, so D4 covers a
      launchd node host; a second run with an Ubuntu node host is optional.
    - C1 to C3 run Compose on Ubuntu.
    - M1 to M5 run on macOS 15 and repeat M1 (opening the unsigned app) on macOS 26.
    - W3 covers Chrome (Windows 11, macOS, Android) and Safari (macOS, iOS 18).

14. **Web Push on a shared computer** (2026-12-22). Notifications show names and
    message text and arrive after the tab is closed, which is what "do not keep data on
    this device" is meant to prevent. While that option is on, Web Push cannot be
    turned on (the page says why), and turning the option on ends this browser's
    subscription.

## M12 Bug fixes and stability

Goal, order and rules: [m12/spec.md](m12/spec.md). The tickets are in `m12/issues/`. They
hold the defects of the review of December 2026, the ones the owner reported from
`v0.11.0-alpha.1`, and the reliability and Web performance items that
[polish.md](polish.md) listed as step 4 of the original M13.

**Released (2026-12-31).** `v0.11.0-alpha.2` is published as a pre-release (tag on
`00d84af9a`) and is in the release index. The first release run stopped at the macOS Rust
tests, before a draft was made: three tests expected something macOS does not do. The
tests were fixed on `main` after the tag (`f18a4e9a6`, `c0c91fff3`), so
`cargo test` on macOS fails at the tagged commit. The product behaves the same. These
tests now run in Check on `main` (`28b386baf`), before a release is tagged.

## M13 Experience and new features

Goal, order and rules: [m13/spec.md](m13/spec.md). The tickets are in `m13/issues/`. Pot
roles (P27) and export (P32, P33) of the original M13 are among them, with their details
in [polish.md](polish.md). What was open of the [combined UI sequence](app-ui-f.md) is the
ticket "The rest of the UI plan is checked and finished"; P72 applies to every ticket.

## M14 Release

Outline: release **pirc 0.11.0**, tag `v0.11.0` (P35). Update `README.md`,
`docs/`, version manifests and any live product labels; run the full validation
requested by the owner; publish the breaking-cutover notice in the changelog.
Android artifacts: the `standard` APK (P81; the `tailscale` one follows with 0.11.1).

Before tagging: the node-host participants and the updater envelope are built and
tested (P66; [updates.md](updates.md), "After M10, before 0.11.0").

Also: enable immutable releases, publish the release, then add 0.11.0 as supported
to the release index; `SECURITY.md` (M9 step 8)
names it as supported; the M9 findings list has no open item the owner has not
accepted. Re-review the new security boundaries in M10–M13: release information and
its checks, updates and Docker (the updater's Docker socket, system and same-user
modes, the update-only node link mode, bound management grants), Web/macOS and pairing, lasting
device permissions, standalone Work, files, notifications with text, and export. Tailscale is
reviewed with 0.11.1.
Record the reviewed revision, regression evidence and any owner-accepted
exceptions locally. The release notes distinguish the fresh start from
0.10.x or earlier from data-preserving updates starting at 0.11.0 (P5, P24).

---

## Carried-over items

Open acceptance gaps, accepted limitations and watch items from the retired plans that
still apply to 0.11.0. Gaps in the backend contracts (native Linux, transitions,
bindings, folders, checkpoints) are listed in
[contracts](../docs/architecture/contracts.md#open-acceptance-gaps). "Old README"
means `git show 162c113b:plans/README.md`; other sources are files in `plans/` as of
that commit.

**Acceptance and validation**

- **M8 (closed)** Required physical Android acceptance A–F is recorded in the
  [checklist](archive/m8-step8-acceptance.md). Optional public-relay test G1 is not
  recorded as passed. For cross-device Web/Android acceptance see the next item.
- **M8** Pairing credential lifetime: rotation before the 30-day expiry versus
  re-pairing, with a near-expiry warning (A7); decided by pairing v2. (old README
  § Existing work 3; mobile.md § Distribution decisions)
- **M6** The native Context inspector is built as a read-only panel (M6 step 10e).
  (old README § Existing work 3)
- **M6** Read-only Settings → Modes page listing each mode, its source file and its
  validation warnings, which today are only logged (M6 step 14). (modes.md § Phase 3)
  Still open: the page lists the modes, but the Gateway reports no source file or
  warnings yet.
- **M11 (closed 2026-12-26)** Device checks without a record. The text of each is in
  [M11](#m11-web-and-macos-cutover), steps 15 and 16; none blocks a pre-release.
  - With `0.11.0-alpha.2`: one fresh phone pairing on a build
    without v1; D1 (the Android in-app update), D2 (participants on two hosts), D4
    (the node host's updater updates itself) and D5 (Compose between real releases).
  - D3: a test at exactly 14 days, and that the next approved plan takes a lapsed node
    along.
  - Web: the refusals of W1 (deny, expiry, five wrong codes), W2 (management approval),
    W3 (Web Push delivery), W4 (the same question on Web and on the phone at once,
    moved from M8), W5 (the approval-mode picker and its warning, and deletion while a
    Node disconnects) and W7 (best effort on a real iPhone: installed-PWA Web Push,
    Safari keyboard and safe areas).
  - Compose: C1 (a fresh install by the guide), C2 (pairing through the owner's proxy)
    and C3 (browser approval of a bound `updates:apply` grant, P48).
  - macOS: M1 to M5 (opening the unsigned app, pairing and the keychain after a
    restart, notifications, the Dock icon, a long conversation).
- **M14** Linux/NixOS: a full agent session with browser on a non-container x86_64
  host at native speed, boot-time tmpfiles, bubblewrap and `/proc` privacy cases (run
  only in Linux CI) and Nix build validation (previously waived). (old README § Manual
  validation; release-0.9.3.md § Remaining release gates)
- **M14** Not covered by macOS end-to-end checks: TLS, a real identity provider,
  phone pairing, push, terminals; TLS fixtures do not verify OS CA updates or
  curl/Git trust stores. (old README § Manual validation; release-0.9.3.md)
- **M14** PTC with real providers: Anthropic direct calls with `null`/extra
  arguments, a real model reading agent-data fences; real-provider smoke tests and
  polyglot evaluation were waived, not passed. (old README § Manual validation,
  § Accepted limitations)
- **M14** Release procedure: Check and Client workflows pass on the exact `main`
  commit before the tag; verify draft assets, checksums and the Android signing
  identity. Distribution (sideload, F-Droid or Play) and production signing are still
  to decide. (release-0.9.3.md; mobile.md § Distribution decisions)
- **M14** Modes guide screenshots. (modes.md § Phase 3)
- **Watch** The one-off `node_link_side_runs` CI timeout, if it recurs. (old README
  § Manual validation)
- **Open, no milestone** On macOS a Node state directory path longer than about 76
  bytes makes the inference socket path exceed the platform limit; the Node exits at
  startup with a clear error. (unified-completion-contracts.md § C0)

**Renderer limitations** (M5 `pirc_render`; tiers 2–3 are frozen, only safety, crash,
resource and isolation fixes; mobile.md § Remaining work, § Deferred presentation and
compatibility boundaries)

- `alert`/`confirm`/`prompt` stay explicit unsupported APIs.
- Dialogs: Tab cycling in a single-control dialog and focus after light dismissal
  differ from Chromium; `TouchEvent` objects are absent; default static positioning
  covers block flow only.
- SVG is painted as one image, without per-shape pointer targets.
- Outside the covered layout subset: floats, sticky, zoom, multicolumn, table
  offsets, fragmented inline geometry, 3D/perspective transforms, `calc()` and
  logical insets, RTL, scroll snap, root horizontal scrolling. A DOM write followed by
  a geometry read without a matching native frame fails explicitly.
- `getComputedStyle()` covers a supplied subset; generic font names and default text
  heights differ from Chromium; two root-height fixtures keep 8 and 17 px of extra
  scroll space.
- Arbitrary sites and frameworks, full browser APIs, third-party cookie policies and
  uncommon HTML5 tree-builder recovery are not guaranteed.

**Accepted limitations** (old README § Accepted limitations unless noted)

- Security limits accepted in
  [security decisions](../docs/architecture/security-decisions.md) stay and are not
  reopened without a new decision; lasting domain allows belong in
  `sandbox.network.allowedDomains`.
- Repository keys preserve path case; `.git` symlinks and absolute `gitdir:` and
  `commondir` are followed; only the normalized key leaves the Node.
- Project deletion applies automatic forget/rollback entries as they stand at
  confirmation; only entries needing a decision are revision-checked; rollback may
  leave memory over budget.
- Teammates and subagents have no browser; the screenshot action log is memory-only
  and lost on Node restart.
- PTC: write-lease coverage of shell writes is partial, plain bash output is
  unlabelled, guests inherit the agent's sandbox rights, operations ignoring abort may
  outlive the grace period, and long waits can fill all slots.
- Oversized work interactions stop memory extraction with a visible budget error;
  nothing is truncated into coverage. Model summaries and extraction need separate
  quality evaluation. (memory-handoff.md § Acceptance gates)

**Watch, do not build yet** (each needs the owner's go-ahead)

- Memory consolidation, only if `memory_full` becomes frequent at 8,000 characters;
  consolidated text never gains `user` origin. (old README § Watch)
- Moving conversations between projects: revisit only if the workflow becomes
  painful. (old README § Watch)
- Memory search quality: an evaluation set, then FTS5 + BM25 with CJK bigrams, then
  optional hybrid search through a Gateway-side embeddings endpoint (the embeddings
  source is undecided; a hosted endpoint receives note text). A vector index only past
  about 50,000 rows per user or 50 ms p95, with a stable `sqlite-vec` that needs no
  `unsafe`. (memory-search.md; old README § Existing work 5)
- GPU in the sandbox: an opt-in Node setting (two Metal rules on macOS, exact device
  binds on Linux, a NixOS device policy). It changes a security boundary and needs a
  recorded decision; open questions: a missing device starts without GPU or refuses,
  and whether to ship `shaderCache`. (sandbox-gpu.md)
- Auto-mode precision: reassess with `scripts/approval-stats.ts` first; then "allow
  again in this session" for the exact action text, soft versus hard danger
  categories, and recording the decision source. (delegation-autonomy.md § Phase 3)
- Classify `browser_click`/`browser_type` on non-localhost origins for network
  provenance. (old README § Existing work 2)
- Project-scoped memory, if reopened: opt-in, scope from the trusted session (never
  agent arguments), proposals bound to a scope generation, not retroactive; it
  isolates projects from each other, not from operators, providers or backups. (old
  README § Project-only memory (B))
- Library extraction: API stabilization, feature-matrix builds, minimal local and
  `Send` consumers and an event-order proof; no crates.io publication without an
  owner decision. (library-extraction.md; [reusable LLM](../docs/architecture/reusable-llm.md))
- Calendar: external sync, invitations, shared calendars, OS integration and
  phone-local offline alarms are out of scope. (calendar.md § Goal and scope)

**Dropped**

- USER-proposal confirmation checks on Android: USER proposals belong to the removed
  assistant (P3). (old README § Existing work 1)
- Observational-memory provenance tagging of page results: the legacy OM archive is
  removed (M2.6). (old README § Existing work 2)
- Fixed Chat/Work tabs derived from `assistant`, retiring `kind` (deleted in M2.3) and
  the Android scratch-mode parity capture: tabs follow P1 and the old Android client is
  deleted (M8). (old README § Existing work 4; modes.md § Phase 3)
- Per-chat `delegation_approval`, relayed delegation approvals and Stop checks:
  assistant delegation is replaced by pot work dispatch (P3, pots.md).
  (delegation-autonomy.md; old README § Existing work 7)
- "Publication requires an explicit request" notes: publication resumes (P11). (old
  README § Existing work 8–9; calendar.md)
- Migrating global USER/MEMORY into project scopes: no data is kept (P5) and pot
  memory is per pot (P8). (old README § Project-only memory (B))
- "Deploy Gateway and Nodes together for the changed deliver body": an old release
  note. (old README § Manual validation)
- Pre-schema-1004 chat deletions, TypeScript protocol incompatibility, TypeScript PTC
  baseline comparison and "never delete old state": no old data or TypeScript
  components (P5; M2.5 refuses old state directories). (old README § Accepted
  limitations)
- A second chat node with its own `chats` workspace, and `workspace.read` for chats:
  the chat node becomes the pot host and pots read workspaces through scoped tools
  (P3, M4). (old README § Watch)
- Activation and cold cutover of existing repository ledgers, TypeScript cutover
  markers, and the Chat-owned personal MEMORY block: no deployed data (P5); pots
  replace the assistant chat (P3, P8). (old README § Memory integration;
  memory-handoff.md)
- Reserved migration numbers in memory-search.md: fresh schema baseline (P5).
- Flutter Web as an "evaluation option" and Chromium-parity growth (dialog
  positioning beyond block flow, invoker scheduling, wider framework coverage):
  decided by P4 and frozen by N1. (mobile.md)
- 0.9.3-specific tag and asset checks: superseded by M14. (release-0.9.3.md)
- Library stages for pots, App connection security and optional Flutter Web
  migration: replaced by pots.md, P16 and P4. (library-extraction.md)
- Chat default mode and forbidden combinations involving `assistant: full`: chat
  mode is removed (M4.10). (modes.md)
