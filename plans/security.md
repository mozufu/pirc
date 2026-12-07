# M9 Security review and hardening

[Open work](README.md) · [Roadmap](roadmap.md) · [Pots](pots.md) · [Security decisions](../docs/architecture/security-decisions.md)

Goal: before pirc 0.11.0, the current implementation (pots, the Flutter client, the Gateway
and the nodes) gets a full security review, the fixes it calls for, and dependency
updates. Every fix lands with a regression test, and the security model the fixes
establish is written down in [Security decisions](../docs/architecture/security-decisions.md).

Why now: the last full review (2026-11-16) predates pots (M4) and the client rewrite
(M5–M8). Pots add autonomous agents that wake each other, keep long-term notes and
start work, so the review covers what an agent can be led to do, not only what a
client or a network peer can do.

**Where findings live.** Findings that describe a weakness which is not fixed yet
are kept in the owner's local review notes, never in this repository (Working rules:
Publishing). This section describes the intended behavior and the steps. Commit
messages describe what a change makes true ("re-check a pot's permissions when an
instruction is delivered"), not what was possible before.

**Model.** The review and the fixes follow a layered model drawn from current
agent-security practice (owner's research notes, 2026-11-27; primary sources are
listed at the end of this section). pirc adopts these principles:

1. **The backend decides, the model does not.** Every effect (opening or instructing
   work, a pot message that wakes someone, a handover, a memory write, an outbound
   request) is allowed or refused by deterministic Gateway or Node code that reads
   the current state at the moment of the effect. Prompts, permission summaries and
   source labels in model input help the model behave; they never enforce anything.
2. **Assume the model is fully misled.** Prompt injection is not solved by any model
   or detector. A defense counts only if it holds when the model does exactly what
   injected text tells it to. Tests use a scripted model that obeys the injection
   (step 9).
3. **Rule of Two per run.** A run should not combine all three of: reading content
   that neither the user nor pirc wrote; reading sensitive data or holding write
   access; changing state or sending outward. When a run needs all three, the third
   goes through the user's approval or a scope the user granted beforehand.
4. **Provenance is data set by the backend.** Where a wake, message or value came from
   is a typed field the Gateway sets from the authenticated actor and carries end to
   end (pots.md, Invariants 1 and 3). A text prefix such as "From <pot>" is
   presentation only.
5. **Memory binds its origin when it is written.** A stored note keeps where it came
   from; a later summary or copy does not raise its trust. Notes from untrusted
   origins inform, never authorize.

Ordering: step 0 first; step 1 (the review) next, its parts in parallel; steps 2–6
(3b included) are designs that the owner reviews before code, then code in the order 2, 3, 3b, 4, 5, 6;
step 7 holds the remaining fixes from step 1 in priority order; step 8 can run any
time after step 0; step 9 grows with steps 2–7; step 10 closes the milestone.
Implementation is done in small steps by delegated agents; the reviewing agent
checks each step against its **Done when**.

## Step 0 — Baseline and inventory

- Record the baseline commit of the review.
- Update the milestone numbers in source comments and documents outside `plans/`
  (P21): `docs/development/gateway-and-node.md`,
  `apps/app/android/app/build.gradle.kts`,
  `apps/app/android/app/src/main/res/xml/network_security_config.xml`,
  `apps/app/android/app/src/main/kotlin/org/mozufu/pirc/background/GatewayHttp.kt`,
  `apps/app/lib/src/connection/pairing.dart`, `apps/app/lib/src/document_host.dart`,
  `apps/app/lib/src/document_host_io.dart`,
  `apps/app/lib/src/settings/pairing_approval.dart`,
  `crates/pirc-gateway/src/auth.rs` (old M9 → M11, M10 → M12, M11 → M14; the
  "M0–M9 records" in `historical-records.md` are the earlier Rust port and stay).
  `README.md`, `docs/development/releasing.md` and `.github/workflows/release.yml`
  already use the new numbers.
- Write the **inventory of sources and sinks** (local notes):
  - _Sources_ of content neither the user nor pirc wrote: every wake source of
    pots.md § Runtime (user message, group message, pot DM, observed event, approval
    result, handover, reminder, autonomy review), tool results of `web_fetch`,
    `web_search` and `browser_*`, files and Git history in workspaces, uploads,
    observed events' text, other pots' messages and notes, and each provider
    adapter's handling of them.
  - _Sinks_: every tool of pot and work mode (`crates/pirc-protocol/src/mode.rs`) that
    changes state or reaches outward, every Gateway route that changes state, every
    place a client renders agent content (links, images, forms, documents).
  - For each pot configuration dimension (reach, observe scopes, work locations and
    their access, DM rules, work models and their mode, autonomy review), which leg
    of the Rule of Two it adds.

**Done when:** the inventory lists every wake source, every mode tool and every
state-changing route, each with the layer that enforces it (Gateway, Node, agent,
client); the milestone numbers outside `plans/` are updated.

**Done (2026-12-07).** Review baseline `cc77cb05`; the inventory was checked again
at `275640ae` against the router construction (every `route` and `merge`), the
Node's internal routes and sockets, the agent operations, the wake sources and the
mode tools. The milestone numbers were updated in `731565cf`.

## Step 1 — Review (parallel parts, no code)

Each part reads code, runs existing tests where useful, and records findings with
their evidence grade: **reproduced** (a test with synthetic data shows it),
**read** (every line on the path was read), **not reproduced** (code suggests it, no
run), **assumption**. Historical results and this round's runs are kept apart; a
skipped test is not a pass (N8). The parts do not overlap:

- **1a Authorization and revocation.** Reach, work locations and access, DM rules
  (`dm_send`/`dm_receive`, selected peers), group mentions, dispatch and execution
  rights, handover re-checks, model approvals, budget requests, take-over, pause and
  archive; for each, whether it is checked at request time, at delivery time, or
  both, and what a change of permissions does to work and threads already open.
- **1b Provenance and dispatch.** How each wake source reaches the model in each
  provider adapter (role, wrapping, escaping), how pot-to-pot and pot-to-work text is
  marked, whether any path lets text stand in for the user (Invariant 1), and which
  decisions depend on the model reading a label correctly.
- **1c Memory and long-lived state.** Pot notes, USER entries, workspace memory,
  observational memory, and anything a run can leave for a later run: reminders,
  `set_autonomy`, `set_thinking`, schedules, files in the pot's directory.
- **1d Execution boundary.** Agent sandbox (Seatbelt, bubblewrap, network proxy), the
  browser (process placement, flags, profile, private-host filtering, downloads),
  the PTC guest, side-panel terminals, outbound network policy, and ways content can
  leave through rendering (remote images, links, forms, documents) on Android, Web
  and macOS.
- **1e Earlier findings.** Each item of the 2026-11-16 review, re-checked on the
  current tree: fixed, changed, still open or no longer applicable.
- **1f Dependencies and supply chain.** `cargo audit`/`cargo deny` over the locked
  tree, Dart/Flutter packages, Android Gradle dependencies, pinned GitHub Actions, the
  Chromium version policy, and what release artifacts contain.

**Done when:** each part has a findings list with grades and a proposed minimal fix,
plus what it did not cover; the owner has the merged priority list (local).

## Step 2 — Authorization at the point of effect

Intended behavior:

- **One decision point.** A single Gateway function decides every pot effect: opening
  work, sending an instruction into work, `message_send`, a group mention that wakes a
  pot, a dispatch to another pot, applying a handover, a dispatch caused by an
  observed event. It is called at delivery, reads the pot's current state, reach,
  locations, access, DM rules and models, and records the decision. Request-time
  checks stay as early feedback; they are never the only check (pots.md, Reach
  levels: "checked when the request is made and again when the work starts").
- **Revocation applies to what is already open.** Narrowing a permission, pausing or
  archiving a pot, or removing a DM peer takes effect at that pot's next effect point,
  including work it opened earlier and DM threads that already exist. A run already
  in progress finishes its current reply; every effect it attempts after the change
  is decided on the new permissions; work it opened stays open for the user (P25).
- **Order revocation and admission explicitly.** For a Gateway effect, commit the
  authorization check and admission together against the current permission
  revision. For a Node effect, carry the bound operation identity and revision to
  the last enforceable admission point and reject stale or unconfirmed authority.
  An effect waiting in a queue has not crossed that point. If revocation wins,
  refuse the effect; if admission wins first, that effect may finish, but its
  authority does not extend to subsequent operations. A lost response is
  reconciled by operation identity, not retried as a new effect.
- **One-time approvals bind the operation.** An "allow once" covers exactly the start
  the user saw: workspace, title, a digest of the instruction, provider, model and
  thinking level. A start that differs in any of these is refused with
  `approval_mismatch`. The approval sheet shows the instruction (collapsed when
  long). An approval also ends when it is used, when the pot's permissions revision
  changes, or after 24 hours.
- Tests: a table test over every effect point × every revocation kind (permission
  narrowed, pot paused, pot archived, peer removed, location made read-only); a
  mutation test that changes each bound field of an approval and expects refusal.

**Done when:** the table and mutation tests pass in conformance; no effect point
calls the pot tools' store functions without the decision function.

## Step 3 — Trust levels, effect classes and the gate

Intended behavior (P29):

- **Every run has an origin**, set by the Gateway: `user` (the user's own message or
  mention), `pot` (another pot's DM, mention, handover or dispatch), `event` (an
  observed event), `self` (a reminder or autonomy review the pot scheduled), `system`
  (approval results and other Gateway cards).
- **Trust belongs to a session context, not to one run.** A pot has one long-lived
  session. The context becomes _external_ as soon as external input is admitted and
  stays there through compaction until the user resets it. For an effect, use
  _external_ if either the context or any input for the run is _external_:
  a clean input never resets an external context.

  | Source                                  | Input trust                                                                                                                                 |
  | --------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------- |
  | Authenticated `user` message or mention | Clean for the user's own text; forwarded or attached content keeps its own provenance.                                                      |
  | `pot` message, handover or dispatch     | The sender's context trust when it sent the text, recorded by the backend (P42); backend routing metadata grants no authority by itself.    |
  | Observed `event`                        | Clean for backend-generated typed facts; external for source free text.                                                                     |
  | `self` reminder or review               | A typed timer alone is clean; reminder text and other saved input inherit the trust recorded when written.                                  |
  | Typed `system` result                   | Clean for backend-generated facts; included material keeps its own trust. Only the separately recorded decision grants its specific effect. |
  | Tool or resource results                | Web and reader content is external; work results inherit the work's trust. Ordinary user-provided files do not lower it by themselves.      |

  Backend-tracked derivatives keep the lowest input trust when copied, summarized,
  saved as a note or reminder, attached to a file, or passed to another pot or work
  session. Unknown provenance on agent-generated or imported material is not a
  clean source. The step 0 inventory must identify where provenance can be enforced;
  where it cannot be established, do not treat the material as clean. Provenance and
  effect authorization are separate: even clean content grants no permission.

- **Every tool has an effect class**, kept in a Gateway and Node table the model never
  sees as a rule it can change:
  - _read_;
  - _internal_: writes only the pot's own state (notes, reminders, its thinking and
    review interval);
  - _reversible effect_: opens or instructs work in a write location (file changes are
    covered by checkpoints), messages or wakes another pot inside pirc;
  - _irreversible or outbound_: `git push` and other network writes from work, sending
    anything beyond pirc, deleting, handing over, starting an `ask` model, asking for
    money, changing any setting other than the pot's own _internal_ ones.
  - _raw page access_ (a pot's `web_read(raw)`, `web_fetch` or `browser_*` page
    read): classed _read_ but always an approval card for pots (P40), even under
    Trusted.

  Classify by the effect the backend can enforce, not by the tool name or the
  model's explanation. If a call can perform several effects, use the most
  restrictive applicable class; an unclassified effect is refused. A general-purpose
  execution call is not considered read-only or reversible unless its boundary
  enforces that restriction.

- **External is the normal state of an active pot (P42).** A pot that reads the web,
  observes events with free text or talks to pots that do will be _external_ almost
  all the time; _clean_ lasts only while it hears from the user and from clean pots.
  This is expected, not a fault: the UI shows the level as a neutral label ("has
  read outside content"), never as a warning, and the presets below are designed
  for a pot that is usually _external_.
- **Existing confirmations count (P42).** Where an effect already has its own user
  confirmation card that binds the exact action (handing over, starting an `ask`
  model, asking for money), that card is the approval the gate needs; no second
  card is shown before it. The card shows that the request came from an _external_
  context. A card that does not bind the exact parameters does not count.
- **Destinations a pot chooses are exits (P41).** Data reaches an attacker only at
  a destination the attacker can read. For pots at _external_ trust:
  - `web_read`'s URL is an exit unless it is, character for character, a URL from
    the user's clean messages, a result URL of the pot's own `web_search` or a link
    of an earlier digest, as recorded by the backend, or matches the pot's outbound
    allowlist (step 6, now required). Any other URL is classed _irreversible or
    outbound_ and follows the preset. An exact match leaves no room to add data.
  - `web_read`'s question goes only to the configured reader provider and a
    `web_search` query only to the configured search provider; neither is a
    destination an attacker can read, so both stay _read_. A search provider that
    fetches URLs from the query is treated like `web_read`.
  - `bash` network from a pot follows the work rule below (sandbox domain allowlist
    only); `unsandboxed_bash` is _irreversible or outbound_.
  - The pot mode lists its tools explicitly instead of `tools: null`
    (`crates/pirc-config/src/modes/pot.md`). `crates/pirc-protocol/src/mode.rs`
    gains tools that are available only when a mode lists them, so `web_read` is
    added for pots without reaching modes that use the default set.
- **Per-pot trust preset**, chosen when the pot is created and in its settings:

  | Preset             | At _external_ trust                                                                                                                                              |
  | ------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- |
  | Strict             | _reversible effect_ and _irreversible or outbound_ calls become approval cards                                                                                   |
  | Standard (default) | _reversible effect_ calls run within the pot's permissions; _irreversible or outbound_ calls become approval cards                                               |
  | Trusted            | the trust level adds no approvals, except a pot's raw page access (P40); the pot's permissions still apply, and the step 5 combination warning must be confirmed |

  At _clean_ trust every preset behaves as today for ordinary effects: permissions
  decide. P40 raw page access still needs its approval. In any row, a missing
  permission, unsupported operation, or stale revision is a refusal, not an approval
  card. A preset cannot widen a permission.

- **The gate** is in the step 2 decision function, in the Node's tool path for work
  sessions, and in the pot's raw page tools (P40). Work opened or instructed from an
  _external_ context starts _external_ and
  uses the opener's preset, so a chain through another pot or a work session cannot
  wash the level clean. Reminders, notes and self-settings written from an _external_
  context carry that level forward (step 4).
- **Network from external work** stays inside the sandbox's domain allowlist even
  where the session's own settings would allow more: a read with data in its address
  is a way out.
- **When the user asked for it.** A user-origin run in an _external_ context still gets
  the card for an _irreversible or outbound_ call, marked "you asked for this in this
  message", answered with one tap: the content of the action may have been changed by
  what the context holds.
- **Batching.** Cards from one causal root are grouped on one sheet. A card can be
  answered "allow for this work for 2 hours" (or another listed duration); the grant
  is bound to the work session, the effect class and the target, and ends early when
  the pot's permissions change. A batch is presentation only: it does not approve
  unseen operations. Show the bound scope and expiry for a time-limited grant; an
  operation-specific allow-once decision keeps the exact binding in step 2.
- **Resetting trust.** **Reset trust** on the pot's settings starts a fresh context:
  the transcript stays readable, but nothing from before is in the model's context any
  more and no summary of it is carried over. Notes and reminders keep their own level
  (step 4); the confirmation says the pot will not remember the conversation.
- **Presentation (advisory).** Each provider adapter shows a non-user wake inside a
  Gateway-made envelope with the typed origin, a per-run random boundary and the
  content escaped so it cannot close the envelope; where a provider supports it,
  external content goes in a tool-result position rather than a user turn. Nothing
  relies on the model honoring this.

**Done when:** origin and trust are stored on every run and context and shown in the
pot's activity and header; the effect table covers every mode tool; conformance with
the scripted obeying model shows, for each preset, which calls run and which become
cards, including chains through a pot and a work session, reminders, and a reset;
envelope escaping has a test with boundary-forging input; the preset picker and reset
have goldens at four widths.

## Step 3b — External content reader

Intended behavior (P30; the owner's idea, 2026-11-28): pots normally read a
model-made digest of a web page instead of the page, and read the page itself only
when they need to.

Design:

- **A reader run** with no tools, no pot memory, no prompt of the pot's and no user
  data other than the optional short question. It sees only the text of the page's
  accessibility tree (which leaves out much hidden text, not all of it; nothing
  relies on this) and that question. It
  holds only one leg of the Rule of Two (untrusted input): it cannot act and has
  nothing private to leak.
- **Typed output**, validated by the Gateway: title, up to N short facts (each length
  capped), the answer to the pot's question if one was given, and links. A link is
  kept only if it appears in the page itself; anything that fails the schema is
  dropped, not repaired.
- **Asking the page.** `web_read(url, question?)` returns the digest; with a question
  the reader answers it from the page, which covers most "find the command / the date
  / the price" needs without the page entering the pot's context.
- **The page itself.** A pot normally uses the digest. It may read the page with
  `web_read(url, raw: true)`, `web_fetch` or `browser_*` only after stating why the
  digest is insufficient and getting the user's approval for that page access (P40).
  The approval is per request or a short task grant bound to the page and reason,
  expires, applies even under Trusted, and is logged in the pot's activity. When
  `browser_*` is approved, the sheet says it uses the workspace's browser profile
  and any logged-in sites. Work sessions keep their existing preset behavior.
- **Trust does not change.** The digest still makes the context _external_: a digest
  written by a model that read a hostile page can carry the hostile page's request
  (summaries are a known laundering path). The reader lowers how often a pot is
  misled and keeps long pages out of its long-lived context; the step 3 gate stays
  the guarantee.
- **Cost and model.** One extra model call per page, charged to the pot's budget and
  causal root. The reader model is an owner-wide setting (a small, cheap model by
  default), separate from the pot's models; a per-pot setting is not planned.
- Later, the same reader may front observed events' free text and long pot messages.

Implementation (`web_read` does not exist yet; today pots and work sessions have
`web_fetch`, which loads the page in the workspace's browser tab):

- **The tool.** Add `web_read` as a listed-only tool in
  `crates/pirc-protocol/src/mode.rs` and to the pot mode's explicit tool list
  (P41), with its prompt in
  `crates/pirc-agent/prompts/tools/`, its PTC signature and untrusted-content note
  in `crates/pirc-agent/src/ptc/signatures.rs`, and its registry entry in
  `crates/pirc-agent/src/ptc/registry.rs` (an untrusted `read`). The step 3 gate
  classes it as _read_; `raw: true` follows P40. The pot mode keeps `web_fetch` and
  the `browser_*` tools, but every `browser_*` call and every `web_fetch` is gated by
  P40; the tool prompt tells the pot to use the digest first and give a reason when
  it cannot.
  Work sessions keep their existing tools and preset behavior.
- **Who fetches the page.** The chat node, in a fresh browser context made for this
  one read: no profile, no cookies or storage from any workspace or earlier read,
  no logged-in state, no downloads and no permission prompts, closed afterwards.
  It uses the same network egress rules and private-host filtering as other agent
  traffic. It never reuses a workspace's browser profile or the pot's own browser tab.
- **Limits.** Page load 30 seconds; the reader gets at most 200,000 characters of
  visible text, cut with a note when longer; the digest holds at most 20 facts of
  300 characters, an answer of 2,000 characters and 50 links. Links are kept only
  for `http(s)` URLs that are not private addresses and appear in the page. A raw
  read is paged and marked untrusted, from the same fresh context.
- **Who runs the reader.** The chat node fetches and extracts the page, then sends
  the reader request through the Gateway's inference path with a distinct `reader`
  purpose, the pot and causal-root identity, and no session messages. The Gateway
  admits budget to that pot and root ([usage.md](usage.md)) and validates the typed
  result; the request contains the page text and the pot's optional question only.
  The question is pot-authored and is sent to the reader provider, so keep it a
  short query and never include pot memory, secrets or session transcripts.
- **The reader model setting.** Settings → Pots → **Reader model**: one model for
  all pots, chosen from the configured providers, with the smallest configured
  model as the default (Gateway route under the existing settings API). Without a
  usable reader model, `web_read` without `raw` fails with a message naming the
  setting, and `raw: true` still needs its P40 approval.

**Done when:** tests that the reader's request carries nothing but the page and
the question, and that the question stays a short query; reader usage is admitted
to the pot and causal root; the fresh context carries no cookie set by a workspace
browser or an earlier read and obeys private-host filtering; the limits hold;
schema validation drops forged, non-http(s) and private-address links and
oversized fields; a pot cannot call `web_fetch`, `browser_*` or `web_read(raw)`
without the P40 approval, and the approval binds the page and reason; a
conformance case where the page tells the reader to tell the pot to push still
meets the step 3 card.

## Step 4 — Memory provenance

Intended behavior (P26):

- Each pot note stores its origin: the run, the run's origin and trust level, and the
  time. Notes are listed to the user with that origin.
- Only entries the user confirmed (USER entries, and pot notes the user promoted) are
  placed in a pot's prompt. Other notes are retrieved with `memory_search` and arrive
  as tool results with their origin, as data.
- A note written at _external_ trust is never promoted automatically and never counts
  as the user's preference or consent. Explicit promotion changes prompt eligibility,
  not provenance; including an external note makes the context external.
- The user can promote, edit or forget any note from the pot's memory screen.

**Done when:** a conformance test shows a note written by a misled run does not reach
the next run's prompt and cannot authorize an effect; the memory screen shows origin
and offers promote.

## Step 5 — Capability combinations

Intended behavior: when a pot is created or its settings are saved, the Gateway
computes which legs of the Rule of Two the configuration holds (external reading,
sensitive access, effect or outbound) and whether the pot acts unattended (autonomy
review on, or observe scopes). When all three legs and unattended action meet, the
settings screen names the combination and asks for explicit confirmation; the step 3
gate still applies afterwards. The confirmation is stored with the settings revision.

**Done when:** the combination is computed in one place with a table test; the
settings screens (new pot, pot settings) show the warning; goldens at four widths.

## Step 6 — Browser and sandbox isolation

Design first for native installations, per platform, then code. M9 does not
depend on container results. M10's container spike owns any additional
containers-only decisions and verifies them against the same invariants.

- Where the agents' Chromium runs relative to the agent sandbox, and whether its own
  renderer sandbox can be on (Linux inside or beside bubblewrap; macOS beside
  Seatbelt). Measure what breaks; choose per platform; document the result in
  [Sandbox and browser](../docs/deploy/sandbox-and-browser.md).
  The first Linux candidate runs beside bubblewrap. Keep Linux's shipped startup
  policy unchanged until both a native Linux CI probe and a run under the actual
  NixOS node service pass. The CI probe runs unprivileged with `NoNewPrivileges`,
  verifies that live renderers have a nested PID namespace and extra seccomp
  filters, and checks that CDP and denied downloads work. Do not relax system-wide
  security policy for this probe. The NixOS check also exercises the packaged
  executable and service restrictions; CI does not stand in for it.
  Both checks passed on 2026-12-02, so Linux now ships with the renderer sandbox
  on, as macOS does. A host that cannot start it gets no browser (fail-closed).
  Where AppArmor restricts unprivileged user namespaces (Ubuntu 23.10 and later),
  the owner installs an AppArmor profile that allows them for the Chromium pirc
  uses; no system-wide setting is changed (owner, 2026-12-03).
- Browser profiles per session or per pot, holding no credentials unless the user
  signs in on purpose; downloads confined; private-host filtering kept.
- An outbound allowlist per pot for `web_read`, browser and fetch, edited in the pot's
  settings; empty by default. Required by P41.

**Temporary pot profiles (P49).** Built. A pot's sessions, including every work session a pot opens, run their browser on a temporary profile that the Node deletes once that browser has exited; **Keep browser logins** keeps one profile per pot instead. Node protocol 20, Gateway schema 1128, Node schema 2104.

- **Which sessions.** Pot sessions (the pots workspace), plus every work session a
  pot opens in a real workspace. The Gateway knows which sessions a pot opened and
  says so when it creates the session (a field on session creation, with a
  `NODE_PROTOCOL_VERSION` bump). The Node chooses the profile from that field, not
  only from the workspace ID. A work session the user opens keeps the workspace
  profile.
- **Lifetime.** The profile is a fresh directory under `pots.d/` when the session's
  first browser starts. It lasts while that Chromium runs, so a multi-step task, a
  login made during a handoff and a form in progress survive within it. When the
  browser closes (idle timeout, session end, node shutdown), the Node deletes the
  directory once Chromium has exited, with the same checks as the current removal
  on session delete. At start the Node removes every directory under `pots.d/` that
  no running browser uses.
- **Keep browser logins.** A pot setting, off by default. When it is on, the pot's
  sessions use one profile per pot that stays until the pot is deleted or the
  setting is turned off (then it is deleted). The step 5 combination counts it as
  sensitive access, so a pot that also reads external content and acts unattended
  needs the explicit confirmation. Turning the setting on or off is a settings
  revision, like any other permission change.
- **What the user sees.** The pot settings screen explains that the pot's browser
  starts signed out each time unless the setting is on. Docs:
  [Sandbox and browser](../docs/deploy/sandbox-and-browser.md) replaces the trade-off
  about shared workspace logins and the one about leftover profiles.

**Done when:** Node tests show a temporary profile deleted after idle close, session
end and a crash leftover at start; a work session opened by a pot never gets the
workspace profile, while one opened by the user does; with **Keep browser logins**
on, a login survives a browser restart and is deleted with the pot; Gateway table
test of the combination with the setting; goldens of the setting.

**Remaining trade-offs (listed 2026-12-03).** The code above is in place. These are
the trade-offs in [Sandbox and browser](../docs/deploy/sandbox-and-browser.md#trade-offs-to-accept)
that are left, with the proposed answer for each. The owner accepts each one or asks
for a fix; the last column records the answer.

| #   | Trade-off                                                                                                                         | Proposed                                                                                                                                                                                                                                  | Owner                              |
| --- | --------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------- |
| 1   | Chromium's browser process runs outside any sandbox, with the node account's rights; only its renderers are sandboxed.            | Accept. A browser-process compromise needs a renderer escape plus a browser bug, and its result equals a compromise of the node account. Keep Chromium current; a Chromium release with a known exploited bug is an advisory case in M10. | accepted (2026-12-04)              |
| 2   | Private-host filtering is a request filter, not network confinement (S18).                                                        | Accept (already a recorded decision). The outbound allowlist controls navigation; a page on an allowed host can still open WebSocket or WebRTC connections elsewhere (S18).                                                               | accepted (2026-12-04)              |
| 3   | Work sessions a pot opens share their workspace's profile, and so its logins.                                                     | Fix with P49: sessions a pot opens get a temporary profile, not the workspace's.                                                                                                                                                          | fix (2026-12-04, P49)              |
| 4   | Where Chromium cannot start its sandbox, there is no browser; no fallback runs without it.                                        | Accept.                                                                                                                                                                                                                                   | accepted (2026-12-03, fail-closed) |
| 5   | Each browsing pot runs its own Chromium, which uses more memory than one shared browser.                                          | Accept. The idle timeout closes the session and, once no session uses the profile, ends its Chromium, so idle pots hold no browser. With P49 the profile is deleted too.                                                                  | accepted (2026-12-04)              |
| 6   | A pot's own profile, with its logins, stays on disk after the pot or its session is deleted; so does the old shared pots profile. | Fixed (2026-12-03) for deleted sessions; P49 removes the rest (trust-reset sessions, crash leftovers). The old shared pots profile stays a manual step, since it can hold the user's logins.                                              | accepted (2026-12-04)              |
| 7   | Linux CI covers Ubuntu 22.04 and the NixOS service only; other distributions and WSL 2 are not tested.                            | Accept for native installs. The M10 step 5a spike checks that Chromium starts its sandbox inside the pirc image, and the image joins Linux CI then.                                                                                       | accepted (2026-12-04)              |

**Done when:** the per-platform decision is documented with what it protects and what
it does not; Linux checks run in Linux CI; the owner accepts the remaining trade-offs.

## Step 7 — Remaining fixes

The findings from step 1 not covered by steps 2–6, one small step each, in the order
of the merged priority list (evidence × impact ÷ cost). Each step names its
regression test. Findings graded "not reproduced" or "assumption" get a test first;
they are fixed when the test confirms them, or closed with the test as evidence.

**Built (2026-12-05 to 12-06):** a pot's instruction is claimed at the Node's last
admission point (step 2); work a deleted pot opened stays under the gate (Strict, at
its recorded trust); a pot changing its own autonomy review or thinking level keeps
the user's approvals and records its origin and trust; observe reads and notes are
decided on the pot's current scope; pot pushes carry fixed text; pots accept the
`max` thinking level.

**Built (2026-12-06), the four items listed for M9:**

1. **The browser handoff field** turns off autocorrect, suggestions, smart quotes
   and dashes, and keyboard learning (`panels_test.dart`).
2. **Host checks by scheme.** `HostGuard::blocked_reason` refuses every scheme but
   `http`, `https`, `ws` and `wss`. The frame check and the request interception
   let a document the page made itself (`about:blank`, `about:srcdoc`, `data:`,
   `blob:`) through by name; `chrome-error:` frames keep their refused-hop check
   (`browser/hosts` unit tests).
3. **Repository memory from a pot's session.** The test showed that an entry
   recorded no trust. An entry whose source is a pot's own session or its work now
   records `trust: "external"`, whatever trust the Node last heard. The Gateway
   lowers a work's trust when it reads outside text without telling the Node, so
   the Node's value can be stale by the end of the turn, when the entry is written.
   This is a safe lower bound, not the work's exact trust; recording the exact
   trust needs the Gateway to tell the Node when a work's trust drops. External
   entries are never placed in a prompt or recalled by an agent (the session's
   `workspace.recall` and the Node's recall route); they stay in the user's view,
   to be forgotten. A fact the user's own session learns again is recorded again
   for agents (`workspace_memory` tests). A commit from a pot's session retires
   only external entries; the other entries it names stay active, and the rest of
   the commit stands (`workspace_memory` tests). The Node's mirror carries `trust`,
   and the Gateway keeps no copy of an entry that has one, so the assistant's
   memory search never lists it and its recall has no copy to fall back on
   (`memory_mirror` and `memory_records` tests).
4. **No version numbers in prose.** The five documents link to
   `NODE_PROTOCOL_VERSION` and the `SCHEMA_VERSION` constants instead.

**Built (2026-12-06 to 12-07), the other step 1 findings:**

1. **A first instruction's model at its claim.** The claim of a work session's
   first instruction is refused unless its model is still one of the pot's direct
   work models, or the user approved this exact start; the pot asks again. Later
   instructions carry no model and are decided as before
   (`a_first_instruction_runs_only_on_a_model_the_pot_still_starts_directly`,
   `a_first_instruction_of_an_approved_ask_start_is_claimed_and_ends_with_the_model`).
2. **Model-chosen text in the Gateway's sentences.** Titles, targets, reasons and
   names a model chose appear in the wakes and system messages the Gateway writes
   as a labelled, escaped, double-quoted value on one line, so they cannot read as
   the Gateway's own words (`pots/tests/quoted_text.rs`).
3. **Work status after revocation.** Once the pot is not active, the work was
   taken over or its location is no longer one the pot directs work in,
   `pot.work.status` returns only the run state, never the answer
   (`work_status_returns_only_the_run_state_once_the_pot_may_not_direct_that_work`).
4. **Group membership at delivery.** A pot removed from a group gets none of the
   group's queued wakes and posts no reply into it
   (`a_pot_removed_from_a_group_gets_none_of_the_users_queued_group_wakes`,
   `a_pot_removed_from_a_group_posts_no_reply_into_it`, and a revocation row in the
   step 2 effects table).
5. **Sandbox namespaces.** On Linux every bubblewrap command also has its own IPC
   and UTS namespaces and, where the kernel has them, its own cgroup namespace
   (`sandbox_linux_readonly`). On macOS the Seatbelt profile allows no POSIX shared
   memory (`a_sandboxed_command_cannot_open_host_posix_shared_memory`).
6. **Core dumps off from the start.** The node sets a soft core size limit of 0
   before it starts anything, so every child inherits it, and on Linux marks
   itself non-dumpable; bubblewrap's long mount list reaches it on an inherited
   descriptor (`process_hardening` tests,
   `the_arguments_file_of_a_long_profile_is_mapped_on_every_spawn`).
7. **The source envelope by default.** Only custom messages that carry the user's
   own words stay a plain user turn; scheduled runs, interruption notes, background
   task notices, compaction summaries and any kind added later reach the model
   inside the envelope (`only_the_listed_kinds_are_a_plain_user_turn`, the wire test
   of every route in `pirc-providers/tests/inference.rs`).
8. **Remote images in the app.** A message's remote image loads only from a public
   address: native builds resolve the host, connect to the checked address, follow
   at most three redirects with the same check, and send no cookies or referrer
   (`public_image_fetch_test.dart`). The Web build's rules arrive with the Web
   cutover (M11).
9. **The node link's credentials before the upgrade.** A handshake to
   `/node/connect` with a missing or wrong node token is answered with HTTP 401 and
   never becomes a WebSocket; a node reports it as a refusal of its credentials
   (`refused_credentials_never_upgrade`, the `node_link` conformance record).

**Still to build:** the sandbox document states which terminals run inside the
sandbox as the node decides it (`isolated_work`, or `host_management` reviewed
each time).

## Step 8 — Dependencies and disclosure

- Update dependencies within their compatible ranges (Cargo, Dart/Flutter, Gradle),
  refresh `cargoHash` in `nix/package.nix`, and re-run the fast checks.
- Add `cargo deny` (advisories, licenses, sources) to the Check workflow; record each
  allowed exception with its reason and an expiry date.
- Add `SECURITY.md` with GitHub private vulnerability reporting, the supported
  versions (from the M10 release index once it exists) and what counts as in scope.

**Done when:** `cargo deny check` passes in CI; `SECURITY.md` is published; the
dependency changes are listed in `CHANGELOG.md` under Unreleased.

## Step 9 — Adversarial tests

- Conformance uses synthetic source data and a scripted model to request effects.
  Use the step 3 source and effect tables as the test oracle: forbidden or stale
  operations never take effect, operations requiring approval wait for the bound
  decision, and permitted operations actually complete. Cover every preset and the
  step 2 revocation ordering, including already-open work and queued effects.
- For each defense of steps 2–6, at least one test written against that defense
  (the attacker knows it): forged envelopes, laundering through notes, reminders,
  another pot or a work session, approval reuse with changed arguments.
- An optional owner-run check with real models; it costs money and is never run by
  an agent without the owner's request (as with real-provider smoke tests).

**Built (2026-12-05 to 12-06):** pot chains in the Gateway crate
(`pots/tests/laundering.rs`): another pot's message with a forged envelope, a group
mention, a handover (proposed by a pot and by the user), a reminder and a note
written by a misled run across a reset, a work session and its result, an observed
event, and an answer reused on changed arguments or a second time. The conformance
harness has no pot sessions, so the pot chains are Gateway crate tests, as for steps
3, 3b and 4; the Node's own classifying and the claim are tested in `pirc-node` and
`pirc-agent`.

**Built (2026-12-06):**

- Chains in `pots/tests/laundering.rs`, each under every preset: a pot that
  changes its own settings from an external context (the settings apply, its
  activity shows external trust, the user's card stays); the wake of an answer,
  for the pot's own card and for a card of its work while the pot is clean; the
  user taking work over or pausing the pot after an instruction was queued (its
  claim is refused; the one claimed before stays claimed).
- `schedule.result`, `calendar.query`, `calendar.get` and `web.search` through
  `agent_ops::run`, from the pot and from its work: each answer makes the asker
  external (`pots/tests/session_ops.rs`).
- The class, outside-content flag and Node gate of each `agent_*` and `browser_*`
  tool, `board_post`, `subagent`, `memory_propose_user` and `background_task`
  (`pirc-protocol` `effect` tests).
- The operations the pot, schedule and calendar parsers accept, read from their
  `match` arms, equal `POT_OPS`.
- `pot.budget.status` runs without a card; `schedule.create`, `update` and
  `delete` are the user's own card with the pot's trust; `schedule.resume` waits
  for an effect card.
- `memory.*` and `recall.remote` are refused for a pot's own session. The test
  found that a mode with both `pot` and full assistant access let a pot write the
  user's assistant memory; a pot's session now never has it.
- A reminder written at external trust and handed over lowers the receiver; a
  review due while the pot is paused stays queued until the resume.
- A handover's reason never reaches the receiver's wake.
- `node_browser_viewer` waits for the state's address, not only its title, after
  each navigation.

**Built (2026-12-07):**

- **Assistant memory and recall in a pot's work** (owner, 2026-12-07). Work a pot
  opened is refused `memory.*` and `recall.remote` as a pot's own session is, in
  every mode and at every trust, for as long as the pot directs it, and its
  `assistant.context` holds the approved USER entries only: the pot reads the
  work's answers, so what the work recalls would reach the pot beyond its reach.
  Once the user takes the work over, the session follows the user's usual rules.
  Work whose pot was deleted is the user's (as its gate run already counts it), so
  it follows the user's usual rules too; the owner may decide otherwise. The test
  showed that a mode with full assistant access let pot work write a note. Test:
  each operation refused for pot work under every preset, at clean and external
  trust, in a mode with and without full assistant access, and allowed again after
  a take-over or the pot's deletion (`pots/tests/session_ops.rs`).

**Still to build:**

- The owner publishes the table of sources and sinks with their tested policy class
  in this section.

**Done when:** the suite runs in Linux CI, every source and sink is mapped to a
tested policy class (or a reason it cannot occur), and each class has an allowed
case where applicable and a refusal or approval case where required. Distinct
enforcement paths are tested separately.

## Step 10 — Close

Re-run the step 1 checklist on the final tree; mark each finding fixed, accepted
(with the owner's reason) or moved; update `docs/architecture/security-decisions.md`
with the model above; set the status row. M14 re-reviews security boundaries
added or changed after this milestone; M9 does not certify those later changes.

**Not in M9:** separating a trusted planner from a quarantined model (CaMeL-style
dual models), learned injection detectors, and fine-tuned models. They may be
reconsidered after the release; the steps above do not depend on them.

**Primary sources** (claims are the authors' own unless noted):
Meta, _Agents Rule of Two_ (2025-10);
OpenAI, _Designing AI agents to resist prompt injection_ (2026-03);
Anthropic, _Mitigating the risk of prompt injections in browser use_ (2025-11) and
_Claude in Chrome is generally available_ (2026-08);
Beurer-Kellner et al., _Design Patterns for Securing LLM Agents against Prompt
Injections_, arXiv 2506.08837;
Debenedetti et al., _CaMeL_, arXiv 2503.18813;
Nasr et al., _The Attacker Moves Second_, arXiv 2510.09023;
Ma et al., _ROPE_, arXiv 2608.27496;
Zheng et al., _APEX_, arXiv 2610.06966;
Hempel et al., _Kairos_, arXiv 2610.18457;
Lim et al., _SPILLWAY_, arXiv 2611.07222;
Xu et al., _CapLite_, arXiv 2611.17115;
Louck, _Non-Malleable, Origin-Bound Authority_ (TMA-NM), arXiv 2606.24322;
Li et al., _SAFE-Mem_, arXiv 2610.22959;
Karunanidhi, _Utility Under Attack_, arXiv 2608.21230;
OWASP, _MCP Security Cheat Sheet_.
