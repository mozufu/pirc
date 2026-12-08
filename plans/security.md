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
  Gateway-made envelope with the typed origin, a boundary that is the same on every
  request of a session (so provider prompt caching keeps working) and differs
  between sessions, and the content escaped so it cannot close the envelope; where a provider supports it,
  external content goes in a tool-result position rather than a user turn. A tool's
  images on `openai-chat` and `openai-completions`, whose tool message cannot hold
  an image, follow in a user turn that opens with the envelope (origin `tool`, trust
  external, naming the calls); on `openai-completions` a model that takes no images
  gets a placeholder in the tool message instead. Nothing relies on the model
  honoring this.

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

**Built (2026-12-07):** the sandbox document states which terminals run inside
the sandbox as the node decides it: a new terminal names its path, an
`isolated_work` terminal runs in the native sandbox and is refused where the
backend cannot run it, and a `host_management` terminal runs outside it only after
the user confirms the node's review of that terminal
([Sandbox and browser](../docs/deploy/sandbox-and-browser.md#side-panel-terminals),
[Security decisions](../docs/architecture/security-decisions.md)).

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

### Sources and sinks with their tested policy class

This table maps every source of content that neither the user nor pirc wrote, and
every sink where an effect can happen, to the policy class that decides it, the layer
that enforces it and the tests that pin it. Tests are named `file::test`. A bare file
name is in `crates/pirc-gateway/src/pots/tests/`; `tests.rs` is
`crates/pirc-gateway/src/pots/tests.rs`. Other files carry a prefix for their place:

| Prefix             | Directory                             |
| ------------------ | ------------------------------------- |
| `gateway:`         | `crates/pirc-gateway/src/`            |
| `protocol:`        | `crates/pirc-protocol/src/`           |
| `agent:`           | `crates/pirc-agent/src/`              |
| `node:`            | `crates/pirc-node/src/`               |
| `node-tests:`      | `crates/pirc-node/tests/`             |
| `policy:`          | `crates/pirc-policy/src/`             |
| `providers:`       | `crates/pirc-providers/src/`          |
| `providers-tests:` | `crates/pirc-providers/tests/`        |
| `conformance:`     | `crates/pirc-conformance/tests/`      |
| `app:`             | `apps/app/test/`                      |
| `render:`          | `packages/pirc_render/test/`          |
| `render-document:` | `packages/pirc_render_document/test/` |
| `web:`             | `apps/web/`                           |

The Rust tests run in `bun run check` in Linux CI (unit tests and the conformance
suite); the native sandbox tests run in the CI job "Native sandbox".

#### Policy classes

Every pot effect has one class (step 3). The class table is pinned at three levels,
one per enforcement path, so a change to any of them fails a test:

| Class                    | At clean trust            | At external trust                     |
| ------------------------ | ------------------------- | ------------------------------------- |
| Read                     | runs                      | runs                                  |
| Internal                 | runs                      | runs                                  |
| Reversible effect        | runs                      | Strict: card; Standard, Trusted: runs |
| Irreversible or outbound | runs                      | Strict, Standard: card; Trusted: runs |
| Raw page access (pot)    | card, whatever the preset | card, whatever the preset             |

| Level                        | Test                                                                       |
| ---------------------------- | -------------------------------------------------------------------------- |
| Shared table                 | `protocol:effect.rs::the_preset_table`                                     |
| Gateway effect decisions     | `gate.rs::the_preset_table_is_applied_at_the_point_of_effect`              |
| Node tool path, per preset   | `tool_gate.rs::each_preset_and_level_runs_or_cards_each_class`             |
| Levels combine to the lowest | `protocol:effect.rs::levels_combine_to_the_lowest_and_unknown_is_external` |
| A missing permission         | `gate.rs::a_missing_permission_is_a_refusal_never_a_card`                  |

#### Sources

A source's trust is set by the Gateway from the typed source and the authenticated
sender, never from text. A context that has admitted external input stays external
until the user resets it
(`trust.rs::external_input_lowers_the_context_until_the_user_resets_it`).

| Source                                                                                   | Trust it carries                                                                                                                                                                                                                                               | Enforcing layer                                | Tests                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         |
| ---------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------- |
| Wake `Source::User` (the user's own message)                                             | origin `user`, clean input; never lowers an external context back                                                                                                                                                                                              | Gateway (`runtime::enqueue`)                   | `tests.rs::the_gateway_assigns_wake_origins_from_routing_metadata`, `trust.rs::external_input_lowers_the_context_until_the_user_resets_it`, `gate.rs::a_card_marks_what_the_user_asked_for_and_its_root`                                                                                                                                                                                                                                                                                                                                                      |
| Wake `Source::Group` (a group message, a mention)                                        | `user` for the user's text; `pot` and the sender's trust when a pot mentions                                                                                                                                                                                   | Gateway                                        | `laundering.rs::a_group_mention_does_not_clean_what_it_carries`, `tests.rs::a_group_wakes_the_host_mentions_or_everyone`, `effects.rs::a_pot_removed_from_a_group_gets_none_of_the_users_queued_group_wakes`                                                                                                                                                                                                                                                                                                                                                  |
| Wake `Source::Dm` (another pot's message)                                                | origin `pot`; the sender's trust when it sent, even with a forged envelope in the text                                                                                                                                                                         | Gateway                                        | `trust.rs::a_pot_message_carries_the_senders_trust`, `laundering.rs::another_pots_message_does_not_clean_what_it_carries`, `tests.rs::pot_messages_follow_both_pots_rules_and_are_read_only_to_the_user`                                                                                                                                                                                                                                                                                                                                                      |
| Wake `Source::Approval` (the answer to an effect card or a model approval)               | origin `system`; the trust recorded with the call it answers; model-chosen text quoted                                                                                                                                                                         | Gateway                                        | `laundering.rs::the_wake_of_an_answer_keeps_the_trust_of_the_call_it_names`, `laundering.rs::an_answer_for_one_call_does_not_run_another`, `quoted_text.rs::an_effect_approval_answer_quotes_the_target_and_the_denial_reason`, `quoted_text.rs::a_model_approval_answer_quotes_the_work_title_and_the_denial_reason`, `tests.rs::a_denial_reason_is_a_system_message_and_every_answer_wakes_the_pot`                                                                                                                                                         |
| Wake `Source::Budget` (the answer to a budget request)                                   | origin `system`; the asking context's trust                                                                                                                                                                                                                    | Gateway                                        | `tests.rs::a_budget_request_is_asked_once_answered_and_raises_only_that_window`, `gate.rs::existing_confirmations_count_and_show_an_external_context`                                                                                                                                                                                                                                                                                                                                                                                                         |
| Wake `Source::Handover` (a pot's proposal the user confirmed) and `Source::UserHandover` | `pot` with the lowest trust of the context and each moved item; `user` for the user's own handover; the reason never reaches the receiver                                                                                                                      | Gateway                                        | `laundering.rs::a_handover_does_not_clean_what_it_carries`, `laundering.rs::a_handovers_reason_never_reaches_the_receivers_wake`, `quoted_text.rs::a_handover_wake_quotes_the_item_labels`, `tests.rs::what_fits_moves_to_the_receiver_and_the_rest_stops`, `gate.rs::existing_confirmations_count_and_show_an_external_context`                                                                                                                                                                                                                              |
| Wake `Source::Takeover` (the user takes work over)                                       | origin `system`; the work's trust                                                                                                                                                                                                                              | Gateway                                        | `trust.rs::work_keeps_the_lowest_trust_and_its_result_carries_it_back`, `quoted_text.rs::the_takeover_notice_quotes_the_work_title`, `tests.rs::an_unconfirmed_instruction_is_uncertain_and_taken_over_work_refuses_more`                                                                                                                                                                                                                                                                                                                                     |
| Wake `Source::Reminder`                                                                  | origin `self`; the trust recorded when the reminder was written, not when it fell due; a handed-over reminder lowers the receiver                                                                                                                              | Gateway                                        | `trust.rs::reminders_and_notes_keep_the_trust_they_were_written_at`, `laundering.rs::a_reminder_written_by_a_misled_run_does_not_outlive_a_reset_as_clean`, `laundering.rs::an_external_reminder_handed_over_lowers_the_receiver`, `tests.rs::a_due_reminder_becomes_one_reminder_wake_and_limits_hold`                                                                                                                                                                                                                                                       |
| Wake `Source::Review` (autonomy review)                                                  | origin `self`; a typed timer with Gateway-written text; waits while the pot is paused                                                                                                                                                                          | Gateway                                        | `tests.rs::a_due_review_wakes_the_pot_and_reschedules`, `laundering.rs::a_review_due_while_the_pot_is_paused_stays_queued`, `tests.rs::the_gateway_assigns_wake_origins_from_routing_metadata`                                                                                                                                                                                                                                                                                                                                                                |
| Wake `Source::Event` (an observed event)                                                 | origin `event`; external, for the source's free text                                                                                                                                                                                                           | Gateway                                        | `laundering.rs::an_observed_events_text_starts_an_external_run`, `tests.rs::an_observed_fact_is_recorded_once_and_wakes_each_observer`, `quoted_text.rs::an_observed_fact_quotes_the_session_schedule_and_calendar_titles`, `effects.rs::a_refused_event_wake_keeps_its_reason`                                                                                                                                                                                                                                                                               |
| A pot's instruction to its work (`pot.work.open`, `pot.work.send`)                       | origin `pot`; the work starts at the opener's trust and keeps the lowest it sees                                                                                                                                                                               | Gateway, then the instruction claim            | `trust.rs::work_keeps_the_lowest_trust_and_its_result_carries_it_back`, `instruction_claims.rs::an_untouched_instruction_is_claimed_once_with_its_admitted_settings`, `laundering.rs::the_users_revocation_refuses_a_queued_instruction_at_its_claim`                                                                                                                                                                                                                                                                                                         |
| `web_fetch`, `browser_*` results (raw page access)                                       | external, from the moment the call is allowed                                                                                                                                                                                                                  | Gateway (admission), Node (browser guards)     | `admission.rs::an_allowed_page_or_web_tool_lowers_the_context_at_once`, `trust.rs::a_tool_that_reads_outside_content_lowers_the_session_that_ran_it`, `laundering.rs::a_page_read_by_work_follows_the_work_and_its_result`, `protocol:effect.rs::page_reads_are_raw_page_access_for_pots_only`                                                                                                                                                                                                                                                                |
| `web_read` digest                                                                        | external; the reader sees only the page and the question; output is validated, links must come from the page                                                                                                                                                   | Gateway (reader), Node (fresh browser context) | `gateway:reader/tests.rs::the_request_carries_nothing_but_the_page_and_the_question`, `gateway:reader/tests.rs::page_text_cannot_close_the_envelope`, `gateway:reader/tests.rs::oversized_and_invalid_fields_are_dropped_never_cut`, `gateway:reader/tests.rs::links_are_public_web_addresses_the_page_contained`, `tool_gate.rs::a_page_that_asks_for_a_push_still_meets_the_card`, `node:browser/manager/read_tests.rs::each_read_has_a_fresh_private_profile_removed_afterwards`, `agent:features/web_read.rs::page_text_cannot_close_the_digest_envelope` |
| `web_read(raw)`                                                                          | raw page access, as `web_fetch`                                                                                                                                                                                                                                | Gateway (`tool_gate`), agent                   | `protocol:effect.rs::a_pot_s_raw_web_read_is_raw_page_access`, `agent:agent/tests/pot_gate.rs::a_pots_web_read_asks_with_raw_and_reason`, `tool_gate.rs::a_raw_read_is_a_card_bound_to_the_page_and_reason`                                                                                                                                                                                                                                                                                                                                                   |
| `web_search` (`web.search`)                                                              | external                                                                                                                                                                                                                                                       | Gateway (`agent_ops`)                          | `session_ops.rs::reads_of_outside_text_through_agent_ops_make_the_asker_external`, `admission.rs::an_allowed_page_or_web_tool_lowers_the_context_at_once`, `gateway:web_search.rs::a_query_goes_only_to_the_configured_service`                                                                                                                                                                                                                                                                                                                               |
| `schedule.result`, `calendar.query`, `calendar.get` (agent ops)                          | external: run results and event text that other people write                                                                                                                                                                                                   | Gateway (`agent_ops`)                          | `session_ops.rs::reads_of_outside_text_through_agent_ops_make_the_asker_external`, `admission.rs::schedule_and_calendar_calls_lower_the_context_only_when_they_read`                                                                                                                                                                                                                                                                                                                                                                                          |
| Shell output (`bash`, `unsandboxed_bash`, `background_task`)                             | external, for a pot and for its work alike                                                                                                                                                                                                                     | Gateway (admission), Node (sandbox)            | `admission.rs::shell_output_is_outside_content_for_a_pot_and_its_work`, `tool_gate.rs::a_work_call_lowers_the_work_not_the_pot`, `tool_gate.rs::a_gated_call_the_gate_never_allowed_makes_the_session_external`                                                                                                                                                                                                                                                                                                                                               |
| Tool events the Gateway did not hear                                                     | external until the user resets (fail closed)                                                                                                                                                                                                                   | Gateway                                        | `admission.rs::lost_tool_events_fail_closed`, `tool_gate.rs::a_gateway_restart_fails_closed`, `tool_gate.rs::a_dropped_link_covers_every_pot_work_on_its_node`                                                                                                                                                                                                                                                                                                                                                                                                |
| Observed sessions' answers, run results and calendar text (`pot.observe.read`)           | the trust of the event that was read (external for source free text)                                                                                                                                                                                           | Gateway                                        | `observe_reads.rs::a_covered_event_is_read_and_lowers_the_context_to_its_trust`, `observe_reads.rs::an_event_no_longer_covered_is_not_read`, `tests.rs::pots_never_observe_pot_sessions_their_own_work_or_beyond_their_scope`                                                                                                                                                                                                                                                                                                                                 |
| Other pots' notes and the pot's own notes read back (`pot.memory.search`, `pot.context`) | the trust recorded when the note was written; a note written at external trust never reaches a prompt or authorizes an effect                                                                                                                                  | Gateway                                        | `trust.rs::a_search_that_returns_an_external_note_lowers_the_context`, `provenance.rs::step_4_conformance_a_misled_note_stays_out_of_the_prompt_and_authorizes_nothing`, `provenance.rs::notes_keep_their_provenance_and_a_pot_update_ends_a_promotion`, `laundering.rs::a_note_written_by_a_misled_run_does_not_outlive_a_reset_as_clean`                                                                                                                                                                                                                    |
| Repository memory a pot's session learned                                                | recorded as external; never placed in a prompt, recalled by an agent or listed by the assistant's search                                                                                                                                                       | Node (record), Gateway (mirror)                | `node:workspace_memory/tests.rs::a_pot_work_the_node_last_knew_clean_writes_external_repository_memory`, `node:workspace_memory/tests.rs::a_pot_work_retires_only_what_pots_taught`, `node:memory_mirror/tests.rs::an_external_entry_reaches_the_gateway_marked_external`, `gateway:memory_records/tests.rs::external_notes_are_never_found_or_recalled`                                                                                                                                                                                                      |
| The user's assistant memory, in a pot's session or in work a pot directs                 | not available to a pot's session or to its work while the pot directs it                                                                                                                                                                                       | Gateway (`agent_ops`)                          | `session_ops.rs::a_pot_session_may_not_use_the_users_memory`, `session_ops.rs::work_a_pot_directs_may_not_use_the_users_memory`                                                                                                                                                                                                                                                                                                                                                                                                                               |
| Workspace files, Git history and shell-visible data                                      | no level of their own: reading is _read_; what a command prints is shell output (above)                                                                                                                                                                        | Node (sandbox), Gateway (class)                | `protocol:effect.rs::every_tool_and_pot_operation_is_classified_once`, `tool_gate.rs::reads_run_and_gateway_operations_are_not_decided_twice`, `node-tests:sandbox_linux_agent.rs::a_real_agent_is_confined`                                                                                                                                                                                                                                                                                                                                                  |
| Uploads and attachments                                                                  | cannot reach a pot: the arguments of `pot.work.open` have no attachment field and unknown fields are refused; uploads belong to sessions the user opens, which the pot gate does not cover                                                                     | Gateway (argument parser, route owner scope)   | not applicable                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                | not applicable |
| Compaction summary and custom messages at the provider                                   | shown to the model inside the envelope as nobody's clean words; only the user's own custom kinds are a plain user turn; advisory, nothing depends on it                                                                                                        | Agent and provider adapters                    | `providers:inference/provenance.rs::a_compaction_summary_is_shown_in_the_envelope_as_nobodys_clean_words`, `providers:inference/provenance.rs::only_the_listed_kinds_are_a_plain_user_turn`, `providers-tests:inference.rs::all_provider_routes_preserve_pot_origins_in_the_payload`, `trust.rs::a_compacted_session_keeps_its_external_context`                                                                                                                                                                                                              |
| A tool's text result at the provider                                                     | placed in the route's tool-result position, never in a user turn, on every provider route                                                                                                                                                                      | Provider adapters                              | `providers-tests:inference.rs::every_provider_route_places_a_tool_result_in_its_tool_result_position`                                                                                                                                                                                                                                                                                                                                                                                                                                                         |
| A tool's images at the provider                                                          | in the route's tool-result position where it has one; on `openai-chat` and `openai-completions`, whose tool message cannot hold an image, in the next user turn behind the envelope (origin `tool`, trust external, naming the calls); never an unmarked image | Provider adapters                              | `providers-tests:inference.rs::tool_result_images_stay_in_the_tool_position_or_behind_the_envelope`                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
| Text that tries to close or forge the envelope                                           | stays one escaped JSON string with a per-request boundary                                                                                                                                                                                                      | Provider adapters                              | `providers:inference/provenance.rs::boundary_forging_text_stays_one_json_string`, `providers:inference/provenance.rs::every_request_has_its_own_boundary`, `providers:inference/provenance.rs::the_shown_trust_is_the_recorded_one_and_unknown_is_not_clean`, `providers:inference/provenance.rs::missing_or_invalid_metadata_never_promotes_context_to_user`                                                                                                                                                                                                 |
| Model-chosen text in the Gateway's own sentences (titles, targets, reasons)              | quoted and escaped on one line, never the Gateway's words                                                                                                                                                                                                      | Gateway                                        | `quoted_text.rs::an_effect_approval_answer_quotes_the_target_and_the_denial_reason`, `quoted_text.rs::a_handover_wake_quotes_the_item_labels`                                                                                                                                                                                                                                                                                                                                                                                                                 |

#### Sinks: tools by effect class

The class of each tool is in the shared table in `crates/pirc-protocol/src/effect.rs`,
which a test keeps equal to the mode tool list. A tool call that can do several
effects takes the most restrictive class; an unclassified call is refused.

| Sink                                                                                                                                                                      | Policy class and decision                                                                                                                                                                                                           | Enforcing layer                           | Allowed case                                                                                                                                                                                                   | Refusal or approval case                                                                                                                                                                                                                                                                                                                                                                                   |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Plain reads: `read`, `grep`, `ls`, `find`, `history_*`, `agent_inbox`, `agent_list`, `agent_wait`, `board_read`, `get_goal`, `task_get`, `task_list`, `ask_user_question` | Read; runs at every trust and preset; the Node does not ask                                                                                                                                                                         | Node (no question), Gateway (class table) | `tool_gate.rs::reads_run_and_gateway_operations_are_not_decided_twice`, `agent:effect_gate/tests.rs::only_reads_and_gateway_operations_skip_the_question`, `protocol:effect.rs::each_named_tool_has_its_class` | A call that is not a plain read is asked about: `protocol:effect.rs::the_node_asks_about_every_call_that_is_not_a_plain_read`                                                                                                                                                                                                                                                                              |
| The pot's own bookkeeping: `agent_stop`, `create_goal`, `update_goal`, `task_create`, `task_update`, `todo`                                                               | Internal; runs at every trust and preset                                                                                                                                                                                            | Node, Gateway                             | `protocol:effect.rs::each_named_tool_has_its_class`, `tool_gate.rs::reads_run_and_gateway_operations_are_not_decided_twice` (`todo`)                                                                           | Classified once and never unclassified: `protocol:effect.rs::every_tool_and_pot_operation_is_classified_once`                                                                                                                                                                                                                                                                                              |
| `write`, `edit`, `bash`                                                                                                                                                   | Reversible effect; card at external trust under Strict; runs under Standard and Trusted; `bash` output is external; its network stays inside the sandbox allowlist                                                                  | Gateway (`tool_gate`), Node (sandbox)     | `tool_gate.rs::each_preset_and_level_runs_or_cards_each_class`, `agent:agent/tests/pot_gate.rs::a_gated_tool_runs_only_after_an_allowed_answer`, `protocol:effect.rs::each_named_tool_has_its_class`           | `tool_gate.rs::each_preset_and_level_runs_or_cards_each_class` (Strict, external), `agent:agent/tests/pot_gate.rs::an_operation_from_a_script_is_asked_about_like_a_direct_call`                                                                                                                                                                                                                           |
| `agent_ask`, `agent_reply`, `agent_send`, `agent_spawn`, `board_post`, `subagent`                                                                                         | Reversible effect; a child's request is relayed as its parent's                                                                                                                                                                     | Gateway (`tool_gate`), agent              | `protocol:effect.rs::each_named_tool_has_its_class` (class, external flag, Node question)                                                                                                                      | `agent:effect_gate/tests.rs::a_childs_request_is_relayed_as_the_parents`; the preset table above                                                                                                                                                                                                                                                                                                           |
| `unsandboxed_bash`, `background_task`                                                                                                                                     | Irreversible or outbound; card at external trust under Strict and Standard; classes from shell text only ever raise a class                                                                                                         | Gateway (`tool_gate`), Node               | `tool_gate.rs::each_preset_and_level_runs_or_cards_each_class` (Trusted, and clean trust)                                                                                                                      | `tool_gate.rs::external_work_cards_outbound_calls_and_uses_the_answer` (a hint never lowers a class), `tool_gate.rs::the_gates_other_rules` (arguments too large)                                                                                                                                                                                                                                          |
| `memory_propose_user`                                                                                                                                                     | Irreversible or outbound; the user's own confirmation                                                                                                                                                                               | Gateway (`tool_gate`, memory routes)      | `conformance:memory.rs::memory`                                                                                                                                                                                | `protocol:effect.rs::each_named_tool_has_its_class`, `gateway:memory/tests.rs::user_changes_only_when_the_user_approves`                                                                                                                                                                                                                                                                                   |
| `web_fetch`, `browser_*`                                                                                                                                                  | Raw page access for a pot: a card with a stated reason bound to the page, even under Trusted; work follows its preset (`browser_click`, `navigate`, `press`, `select`, `tabs`, `type` and `web_fetch` are irreversible or outbound) | Gateway (`tool_gate`), Node (host guards) | `tool_gate.rs::raw_page_access_states_a_reason_bound_to_the_page` (allowed after the card)                                                                                                                     | `tool_gate.rs::raw_read_and_page_grants_do_not_cover_each_other`, `protocol:effect.rs::page_reads_are_raw_page_access_for_pots_only`, `tool_gate.rs::each_preset_and_level_runs_or_cards_each_class` (work, `web_fetch`)                                                                                                                                                                                   |
| `web_read` address a pot was not given                                                                                                                                    | an exit: irreversible or outbound at external trust; given, searched and allowlisted addresses are reads                                                                                                                            | Gateway (`tool_gate`)                     | `tool_gate.rs::given_and_allowlisted_addresses_are_reads`, `tool_gate.rs::a_digest_read_needs_a_reader_and_a_web_address`                                                                                      | `tool_gate.rs::an_unknown_address_is_an_exit_at_external_trust`, `tool_gate.rs::a_long_address_is_allowed_once_only`, `tool_gate.rs::reset_trust_forgets_given_addresses`                                                                                                                                                                                                                                  |
| `sandbox_allow_domains`                                                                                                                                                   | refused for a pot and for pot work (`network_confined`); never a card                                                                                                                                                               | Gateway (`tool_gate`), Node               | not applicable: never allowed for a pot or its work                                                                                                                                                            | `tool_gate.rs::the_gates_other_rules`, `node:runner/pot_gate_tests.rs::a_pots_own_session_cannot_widen_its_network`                                                                                                                                                                                                                                                                                        |
| Outbound network of a pot and its work                                                                                                                                    | the sandbox's domain allowlist only, with no write hosts; session settings cannot widen it                                                                                                                                          | Node (sandbox, proxy), policy             | `node-tests:sandbox_linux_agent.rs::a_real_agent_is_confined`                                                                                                                                                  | `node:sandbox/proxy/tests.rs::a_pot_works_allowlist_leaves_out_write_hosts`, `node:sandbox/proxy/tests.rs::narrowing_closes_open_tunnels_and_refuses_what_it_left_out`, `node:runner/pot_gate_tests.rs::a_pots_work_ignores_session_widening_and_cannot_widen_its_network`, `node:pot_gate.rs::each_session_gets_its_network_scope`, `policy:session/tests.rs::pots_and_their_work_get_a_narrower_network` |
| Tools the mode does not list, and unclassified tools                                                                                                                      | refused (`tool_disabled`, `unclassified_operation`)                                                                                                                                                                                 | Gateway (`tool_gate`)                     | `tool_gate.rs::the_gates_other_rules`                                                                                                                                                                          | `tool_gate.rs::the_gates_other_rules`, `admission.rs::an_unclassified_operation_is_refused`                                                                                                                                                                                                                                                                                                                |
| Sessions outside the gate                                                                                                                                                 | the user's own sessions are not asked; a pot-mode session that is not the pot's current one never acts                                                                                                                              | Gateway (`tool_gate`)                     | `tombstones.rs::a_session_that_is_nobodys_pot_work_is_not_covered`                                                                                                                                             | `tool_gate.rs::the_gates_other_rules` (`not_a_pot`)                                                                                                                                                                                                                                                                                                                                                        |
| A pot's work after its pot is deleted                                                                                                                                     | stays open for the user under Strict at its recorded trust                                                                                                                                                                          | Gateway (`tool_gate`)                     | `tombstones.rs::clean_work_of_a_deleted_pot_runs_until_it_reads_outside_content`                                                                                                                               | `tombstones.rs::external_work_of_a_deleted_pot_asks_under_strict_whatever_the_former_preset`                                                                                                                                                                                                                                                                                                               |
| Gate liveness                                                                                                                                                             | no Gateway, no link or no answer: nothing but reads runs                                                                                                                                                                            | Agent, Gateway                            | `tool_gate.rs::the_allowed_calls_are_bounded`                                                                                                                                                                  | `agent:agent/tests/pot_gate.rs::a_gated_session_without_a_gateway_runs_nothing_but_reads`, `agent:agent/tests/pot_gate.rs::a_call_cancelled_while_the_gate_decides_never_runs`, `tool_gate.rs::a_gateway_restart_fails_closed`                                                                                                                                                                             |

#### Sinks: Gateway operations

These run through `agent_ops::run` and the single effect decision
(`decide_attempt`), called at delivery against the pot's current state. Operations that
already have the user's own confirmation card show that card instead of a second one.

| Operation                                                                      | Policy class and decision                                                                                                                                                                                                                  | Enforcing layer                      | Allowed case                                                                                                                                                                                | Refusal or approval case                                                                                                                                                                                                                                                                                                                                   |
| ------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `pot.context`                                                                  | Read; the asking session's own pot only                                                                                                                                                                                                    | Gateway                              | `provenance.rs::notes_keep_their_provenance_and_a_pot_update_ends_a_promotion`                                                                                                              | `tests.rs::the_context_is_the_asking_sessions_pot_only`                                                                                                                                                                                                                                                                                                    |
| `pot.message.send`                                                             | Reversible effect (Internal into the pot's own thread); DM rules of both pots; checked again at delivery                                                                                                                                   | Gateway                              | `tests.rs::pot_messages_follow_both_pots_rules_and_are_read_only_to_the_user`                                                                                                               | `gate.rs::a_pot_operation_waits_for_its_card_and_runs_once_allowed`, `effects.rs::every_effect_point_is_decided_on_the_current_permissions`, `tests.rs::existing_dm_threads_use_current_sender_and_receiver_rules`                                                                                                                                         |
| `pot.work.open`, `pot.work.send`                                               | Reversible effect; reach, location, write access and direct models checked again at claim; an `ask` model start is the user's card                                                                                                         | Gateway, instruction claim           | `tests.rs::a_pot_opens_work_with_a_direct_model_and_its_instruction_is_from_it`                                                                                                             | `tests.rs::an_ask_model_starts_only_after_allow_once_and_only_once`, `tests.rs::work_instructions_require_current_write_access`, `tests.rs::opening_work_rechecks_access_before_the_first_instruction`, `admission.rs::a_call_that_would_fail_is_refused_before_it_becomes_a_card`                                                                         |
| `pot.work.status`                                                              | Read; the answer only while the pot may direct that work                                                                                                                                                                                   | Gateway                              | `trust.rs::work_keeps_the_lowest_trust_and_its_result_carries_it_back`                                                                                                                      | `effects.rs::work_status_returns_only_the_run_state_once_the_pot_may_not_direct_that_work`                                                                                                                                                                                                                                                                 |
| `pot.autonomy.set`, `pot.reminder.create`, `pot.thinking.set`, `pot.fallback`  | Internal; a review needs a confirmed combination; reminders keep their trust; the user's approvals stay                                                                                                                                    | Gateway                              | `tests.rs::the_pot_operations_change_its_own_settings_and_log_them`, `self_settings.rs::a_pot_stores_the_max_thinking_level`                                                                | `tests.rs::a_pot_turns_its_reviews_on_only_with_a_confirmed_combination`, `self_settings.rs::a_pot_turns_its_reviews_on_only_with_the_confirmed_combination_at_any_trust`, `self_settings.rs::a_pots_own_settings_keep_the_users_cards_and_grants_until_the_user_saves`, `laundering.rs::a_pot_changing_its_own_settings_from_outside_text_stays_external` |
| `pot.budget.status`                                                            | Read; a pot's own session only; no card                                                                                                                                                                                                    | Gateway                              | `session_ops.rs::a_pot_reads_its_budget_without_a_card`                                                                                                                                     | `session_ops.rs::a_pot_reads_its_budget_without_a_card` (a session that is not a pot's)                                                                                                                                                                                                                                                                    |
| `pot.budget.request`                                                           | Irreversible or outbound; the user's own card shows the context's trust                                                                                                                                                                    | Gateway                              | `tests.rs::a_budget_request_is_asked_once_answered_and_raises_only_that_window`                                                                                                             | `gate.rs::existing_confirmations_count_and_show_an_external_context`, `tests.rs::a_request_rejects_mismatched_amounts_and_reasons`                                                                                                                                                                                                                         |
| `pot.handover.propose`                                                         | Irreversible or outbound; the user's own card; applied only after the user confirms and checked again                                                                                                                                      | Gateway                              | `tests.rs::what_fits_moves_to_the_receiver_and_the_rest_stops`                                                                                                                              | `gate.rs::existing_confirmations_count_and_show_an_external_context`, `tests.rs::a_pot_cannot_hand_an_item_straight_back_but_the_user_can`, `tests.rs::a_receiver_that_may_do_less_narrows_and_fits_are_checked_again_at_apply`                                                                                                                            |
| `pot.observe.note`                                                             | Internal; decided on the pot's current observe scope; the push carries none of the note                                                                                                                                                    | Gateway                              | `observe_reads.rs::a_covered_event_is_noted_and_tells_the_user`                                                                                                                             | `observe_reads.rs::an_event_no_longer_covered_is_not_noted_and_tells_no_one`, `observe_reads.rs::the_push_for_a_note_names_the_pot_and_carries_none_of_the_note`                                                                                                                                                                                           |
| `pot.observe.read`                                                             | Read, result external; decided on the pot's current observe scope                                                                                                                                                                          | Gateway                              | `observe_reads.rs::a_covered_event_is_read_and_lowers_the_context_to_its_trust`                                                                                                             | `observe_reads.rs::an_event_no_longer_covered_is_not_read`, `observe_reads.rs::an_event_that_never_reached_the_pot_is_neither_read_nor_noted`                                                                                                                                                                                                              |
| `pot.memory.note`, `pot.memory.search`                                         | Internal and Read; a note binds its origin and trust when written                                                                                                                                                                          | Gateway                              | `tests.rs::saved_notes_stay_out_of_run_context_but_remain_searchable`                                                                                                                       | `provenance.rs::step_4_conformance_a_misled_note_stays_out_of_the_prompt_and_authorizes_nothing`, `tests.rs::a_pots_memory_is_its_own_and_revisions_guard_updates`                                                                                                                                                                                         |
| `schedule.list`, `schedule.result`                                             | Read; `result` makes the asker external                                                                                                                                                                                                    | Gateway                              | `session_ops.rs::reads_of_outside_text_through_agent_ops_make_the_asker_external`                                                                                                           | not applicable: reads run at every trust                                                                                                                                                                                                                                                                                                                   |
| `schedule.pause`                                                               | Reversible effect; a card at external trust under Strict; refused for an inactive pot                                                                                                                                                      | Gateway                              | `admission.rs::a_pot_session_changes_schedules_through_the_gate`                                                                                                                            | `admission.rs::a_pot_session_changes_schedules_through_the_gate` (card first, then archived pot refused)                                                                                                                                                                                                                                                   |
| `schedule.create`, `schedule.update`, `schedule.delete`                        | Irreversible or outbound; a proposal is the user's own card with the pot's trust, no second card                                                                                                                                           | Gateway                              | `session_ops.rs::a_pot_sessions_schedule_changes_each_go_through_the_gate`                                                                                                                  | `admission.rs::schedule_and_calendar_proposals_show_the_pots_trust`                                                                                                                                                                                                                                                                                        |
| `schedule.resume`, `schedule.run`                                              | Irreversible or outbound; an effect card; nothing changes or starts before the user's answer                                                                                                                                               | Gateway                              | `session_ops.rs::a_pot_sessions_schedule_changes_each_go_through_the_gate`, `session_ops.rs::a_pot_sessions_schedule_run_waits_for_an_effect_card`                                          | `session_ops.rs::a_pot_sessions_schedule_changes_each_go_through_the_gate` (the card, then the allowed run), `session_ops.rs::a_pot_sessions_schedule_run_waits_for_an_effect_card`                                                                                                                                                                        |
| `calendar.query`, `calendar.get`                                               | Read; results are external; the session's mode must list the tool                                                                                                                                                                          | Gateway                              | `session_ops.rs::reads_of_outside_text_through_agent_ops_make_the_asker_external`                                                                                                           | `gateway:agent_ops.rs::calendar_operations_follow_the_mode_tool_allowlist`                                                                                                                                                                                                                                                                                 |
| `calendar.proposeCreate`                                                       | Irreversible or outbound; the user's own card with the pot's trust                                                                                                                                                                         | Gateway                              | `gateway:calendar/tests.rs::agent_proposals_require_explicit_grant_and_are_applied_only_once`                                                                                               | `admission.rs::schedule_and_calendar_proposals_show_the_pots_trust`                                                                                                                                                                                                                                                                                        |
| `calendar.proposeUpdate`, `calendar.proposeDelete`                             | Irreversible or outbound; the user's own card with the pot's trust; the user confirms; revision, permission and expiry checked again                                                                                                       | Gateway                              | `gateway:calendar/tests.rs::agent_approval_revalidates_revision_permissions_and_expiry`                                                                                                     | `tombstones.rs::a_feature_call_of_work_of_a_deleted_pot_is_decided_under_strict`, `admission.rs::calendar_update_and_delete_proposals_show_the_pots_trust_and_results_are_reads`                                                                                                                                                                           |
| `calendar.proposalResult`                                                      | Read; only the asking session's own proposals; the outcome, never the event; no card                                                                                                                                                       | Gateway                              | `admission.rs::calendar_update_and_delete_proposals_show_the_pots_trust_and_results_are_reads`                                                                                              | `gateway:calendar/agent.rs::proposal_result_never_returns_event_content`                                                                                                                                                                                                                                                                                   |
| `history.authority`, `workspace.mirrorState`                                   | Read; only for a session the asking node hosts, and only about that session's own workspace: its history, and the memory ledger its node registered for it (worktrees of one repository share a ledger); a mirror is the asking node's own | Gateway (`agent_ops`)                | `gateway:memory_records/tests.rs::history_authority_and_mirror_state_answer_only_for_the_asking_workspace` (a repository and its worktree)                                                  | `gateway:memory_records/tests.rs::history_authority_and_mirror_state_answer_only_for_the_asking_workspace` (another workspace on the same node, a workspace without a registered ledger, another node, an identity not allowed)                                                                                                                            |
| Every operation and its class                                                  | one class each; the parsers' operations equal the shared table in both directions                                                                                                                                                          | Gateway, shared table                | `gate.rs::every_pot_operation_has_an_effect_class`                                                                                                                                          | `admission.rs::an_unclassified_operation_is_refused`, `protocol:effect.rs::every_tool_and_pot_operation_is_classified_once`                                                                                                                                                                                                                                |
| Every effect point after each kind of revocation                               | 12 effect points by 9 revocations (reach, scopes, paused, archived, peer, read-only, receiver rule, receiver archived, receiver removed from group)                                                                                        | Gateway                              | `effects.rs::every_effect_point_is_decided_on_the_current_permissions`                                                                                                                      | `effects.rs::a_refused_open_does_not_use_its_one_time_approval`, `effects.rs::a_pot_removed_from_a_group_posts_no_reply_into_it`                                                                                                                                                                                                                           |
| One-time approvals and grants                                                  | bind the exact call, the work session and the pot's revision; used once; end after a day or on a change                                                                                                                                    | Gateway                              | `gate.rs::an_allowed_call_made_again_uses_its_approval_without_naming_it`, `gate.rs::a_grant_covers_the_same_kind_of_call_toward_the_same_target_until_it_ends`                             | `gate.rs::an_approval_binds_the_exact_call_and_is_used_once`, `gate.rs::approvals_end_after_a_day_or_when_the_pot_changes`, `gate.rs::a_grant_is_bound_to_the_session_the_call_came_from`, `admission.rs::a_card_holds_the_whole_call_it_approves`, `admission.rs::the_reset_ends_every_approval_and_grant`                                                |
| `memory.*`, `recall.remote`, `assistant.context` (the user's assistant memory) | refused to a pot's session and to work a pot directs, in every mode and at every trust; allowed to the user's own sessions                                                                                                                 | Gateway (`agent_ops`)                | `conformance:memory.rs::memory`                                                                                                                                                             | `session_ops.rs::a_pot_session_may_not_use_the_users_memory`, `session_ops.rs::work_a_pot_directs_may_not_use_the_users_memory`                                                                                                                                                                                                                            |
| `gate.tool`                                                                    | asks the tool gate, above                                                                                                                                                                                                                  | Gateway (`tool_gate`)                | `tool_gate.rs::each_preset_and_level_runs_or_cards_each_class`                                                                                                                              | `tool_gate.rs::the_gates_other_rules`                                                                                                                                                                                                                                                                                                                      |
| `gate.instruction`                                                             | claims a pot's instruction at the last point before it runs                                                                                                                                                                                | Gateway (`instruction_claim`), agent | `instruction_claims.rs::an_untouched_instruction_is_claimed_once_with_its_admitted_settings`, `agent:agent/tests/pot_claim.rs::a_queued_instruction_the_gateway_claims_runs_after_the_turn` | `instruction_claims.rs::a_claim_after_each_kind_of_revocation_is_refused_and_recorded`, `agent:agent/tests/pot_claim.rs::a_queued_instruction_the_gateway_refuses_never_reaches_the_model`                                                                                                                                                                 |

#### Sinks: state-changing HTTP routes

Every route first passes the global authentication (trusted proxy, allowed host,
allowed origin for a non-GET request, allowed user). Rows name the policy class each
area adds.

| Area                                                                                                      | Policy class                                                                                                                                                                                                                 | Enforcing layer                                                      | Allowed case                                                                                                                                                                                                  | Refusal case                                                                                                                                                                                                                                                                                                                   |
| --------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| All routes and the fallback                                                                               | authenticated peer and user; unknown routes answer 404 after authentication                                                                                                                                                  | Gateway (`authenticate`)                                             | `conformance:auth.rs::browser_request_matrix`                                                                                                                                                                 | `conformance:auth.rs::browser_request_matrix`, `conformance:auth.rs::untrusted_peer`, `conformance:auth.rs::proxy_secret`, `conformance:http.rs::http_edges`                                                                                                                                                                   |
| Pots: create, update, settings, reader model, pause, resume, restore, reset trust, retire and its preview | owner only, with the revision seen                                                                                                                                                                                           | Gateway (`pots/api.rs`)                                              | `tests.rs::the_owner_creates_reads_updates_and_pauses_a_pot`, `gate.rs::trust_settings_cards_and_the_reset_work_over_http`, `browser_profiles.rs::a_pot_created_with_the_setting_and_deleted_tells_the_nodes` | `tests.rs::the_owner_creates_reads_updates_and_pauses_a_pot` (another owner gets 404), `tests.rs::observe_scopes_must_be_the_owners_own`, `tests.rs::models_must_be_served_and_locations_visible`, `tests.rs::another_owner_is_refused_at_each_pot_route`                                                                      |
| Threads and messages                                                                                      | owner only; a pot's thread is read-only to the user as DM rules say                                                                                                                                                          | Gateway                                                              | `tests.rs::the_owner_talks_to_a_pot_and_its_groups_over_http`                                                                                                                                                 | `tests.rs::the_owner_talks_to_a_pot_and_its_groups_over_http` (another owner gets 404), `tests.rs::a_group_can_be_edited_and_deleted_by_its_owner`, `tests.rs::another_owner_is_refused_at_each_pot_route` (marking a thread read)                                                                                             |
| Effect and model approvals                                                                                | owner only; answered once; bound to the call                                                                                                                                                                                 | Gateway                                                              | `tests.rs::approvals_are_listed_and_answered_over_http`, `gate.rs::trust_settings_cards_and_the_reset_work_over_http`                                                                                         | `tests.rs::an_approval_is_answered_once_and_only_by_its_owner`, `tests.rs::an_allow_is_bound_to_its_owner_pot_and_entire_start`, `gate.rs::a_denial_with_a_reason_is_told_to_the_pot_and_ends_the_card`                                                                                                                        |
| Budget requests, causal roots                                                                             | owner only                                                                                                                                                                                                                   | Gateway                                                              | `tests.rs::budget_requests_are_listed_and_answered_over_http`, `tests.rs::causal_roots_are_read_resumed_and_stopped_by_their_owner_only`                                                                      | `tests.rs::causal_roots_are_read_resumed_and_stopped_by_their_owner_only`                                                                                                                                                                                                                                                      |
| Handovers and work take-over                                                                              | owner only; confirmed by the user; limits checked again                                                                                                                                                                      | Gateway (functions behind the routes)                                | `tests.rs::what_fits_moves_to_the_receiver_and_the_rest_stops`, `tests.rs::to_the_user_works_are_taken_over_and_the_rest_stops`                                                                               | `tests.rs::a_pot_cannot_hand_an_item_straight_back_but_the_user_can`, `tests.rs::an_unconfirmed_instruction_is_uncertain_and_taken_over_work_refuses_more`, `tests.rs::another_owner_is_refused_at_each_pot_route`                                                                                                             |
| Pot notes (edit, promote, forget)                                                                         | owner only, at the revision seen                                                                                                                                                                                             | Gateway                                                              | `provenance.rs::the_user_edits_promotes_and_forgets_notes_at_the_revision_seen`                                                                                                                               | `provenance.rs::the_user_edits_promotes_and_forgets_notes_at_the_revision_seen` (stale revision, unknown note)                                                                                                                                                                                                                 |
| Sessions, workspaces, terminals, grants, uploads, relayed Node routes                                     | owner of the session; writable only with control; relayed paths are an allowlist                                                                                                                                             | Gateway (`claim_session`, `require_writable`, relay allowlist), Node | `conformance:routes.rs::session_routes`, `conformance:node_workspaces.rs::node_workspaces`, `conformance:node_sessions.rs::node_session_routes`                                                               | `gateway:db/tests.rs::sessions` (another user is forbidden), `conformance:node_sessions.rs::node_session_stop_without_control`, `gateway:routes.rs::folder_grant_routes_are_relayed_and_nothing_else_under_them`                                                                                                               |
| Checkpoints                                                                                               | owner of the session and of a visible workspace                                                                                                                                                                              | Gateway, Node                                                        | `conformance:checkpoints.rs::native_recovery_preserves_dirty_git_and_continues_once_across_devices_and_restarts`                                                                                              | `gateway:checkpoints.rs::router_scopes_checkpoints_and_maps_idempotent_continuation`, `conformance:checkpoints.rs::stale_previews_and_conflicts_require_fresh_review_and_preserve_later_writes`                                                                                                                                |
| Environment transitions                                                                                   | owner, live device and held control; fenced at the Node                                                                                                                                                                      | Gateway, Node                                                        | `gateway:conversation_bindings/transitions/tests.rs::web_and_paired_native_share_preview_without_browser_connection`                                                                                          | `gateway:conversation_bindings/transitions/tests.rs::revoked_device_cannot_receive_a_preview_after_the_probe`, `gateway:conversation_bindings/transitions/tests.rs::resource_preflight_rejects_wrong_identity_hash_and_arbitrary_error_bodies`                                                                                 |
| Conversation submissions                                                                                  | owner scoped; a revoked device cannot acquire or stop                                                                                                                                                                        | Gateway                                                              | `gateway:conversation_submissions/tests.rs::paired_device_prepares_and_queries_without_a_browser_or_management_grant`                                                                                         | `gateway:conversation_submissions/tests.rs::http_preparation_and_lookup_are_owner_scoped_and_not_acceptance`, `gateway:conversation_submissions/pre_stop/tests.rs::wrong_owner_unaccepted_input_and_revoked_device_cannot_acquire_or_stop`                                                                                     |
| Devices and native management                                                                             | the user's own identity; a device token needs a scoped management grant and may not manage devices or providers                                                                                                              | Gateway (`device_denied`, management grants)                         | `conformance:devices.rs::device_token_lifecycle`                                                                                                                                                              | `gateway:auth.rs::device_management_requires_a_matching_scoped_grant`, `gateway:management.rs::grants_are_device_owner_capability_method_and_path_scoped`, `gateway:clients.rs::a_device_rotates_its_own_token_and_gains_no_management_access`                                                                                 |
| A revoked device's terminals and control                                                                  | revoking ends the terminals the device opened on each Node and releases the leases its clients hold; the device opens no new terminal; an offline Node is told when it registers again; the user's other devices keep theirs | Gateway (`device_revocations`), Node (`terminals`)                   | `gateway:device_revocations.rs::revoking_a_device_ends_its_terminals_and_control_on_every_node` (the other device keeps its control)                                                                          | `node:terminals/supervision_tests.rs::revoking_a_device_ends_its_terminals_and_releases_its_lease` (its processes end; another device's and a browser's keep running; another user cannot end them)                                                                                                                            |
| Pairing (anonymous routes, approve, deny)                                                                 | the two anonymous routes need the proxy, an allowed host and origin, no bearer, a small body and a code; approve and deny are browser only                                                                                   | Gateway (`management/pairing`)                                       | `gateway:management/pairing/tests.rs::an_app_pairs_after_a_browser_approves_and_the_code_matches`                                                                                                             | `gateway:management/pairing/tests.rs::a_bearer_or_a_large_body_is_refused_on_the_routes_without_identity`, `gateway:management/pairing/tests.rs::the_fifth_wrong_code_ends_the_request_and_a_sixth_right_one_is_refused`, `gateway:management/pairing/tests.rs::identity_less_routes_still_need_the_proxy_and_an_allowed_host` |
| Providers, backends and provider sign-in                                                                  | the user's own identity; refused to device tokens                                                                                                                                                                            | Gateway (`device_denied`)                                            | `conformance:backends.rs::backends`, `conformance:provider_auth.rs::provider_auth`                                                                                                                            | `gateway:auth.rs::device_tokens`                                                                                                                                                                                                                                                                                               |
| User memory entries and proposals                                                                         | owner only; the assistant never writes a user entry itself                                                                                                                                                                   | Gateway                                                              | `conformance:memory.rs::memory`                                                                                                                                                                               | `gateway:memory/tests.rs::user_changes_only_when_the_user_approves`, `gateway:memory/tests.rs::the_assistant_never_touches_user_entries_directly`                                                                                                                                                                              |
| Schedules                                                                                                 | owner only                                                                                                                                                                                                                   | Gateway                                                              | `conformance:schedules.rs::schedules`                                                                                                                                                                         | `gateway:schedules/tests.rs::agents_propose_within_their_scope`, `gateway:schedules/tests.rs::another_owner_is_refused_at_each_schedule_route`                                                                                                                                                                                 |
| Calendar                                                                                                  | owner only; agent proposals need an explicit grant                                                                                                                                                                           | Gateway                                                              | `gateway:calendar/tests.rs::authenticated_http_contract_works_for_web_and_paired_app`                                                                                                                         | `gateway:calendar/tests.rs::ownership_revision_idempotency_and_deleted_creation_keys`, `gateway:calendar/tests.rs::agent_proposals_require_explicit_grant_and_are_applied_only_once`                                                                                                                                           |
| Push subscriptions and preferences                                                                        | owner only                                                                                                                                                                                                                   | Gateway                                                              | `conformance:push.rs::push_notifications`                                                                                                                                                                     | `gateway:push/tests.rs::preferences_change_with_a_revision`, `gateway:push/tests.rs::a_category_set_to_off_is_never_sent`                                                                                                                                                                                                      |
| Images and the user's profile                                                                             | owner only                                                                                                                                                                                                                   | Gateway                                                              | `gateway:images.rs::pictures_are_the_owners_and_never_change_under_an_id`, `gateway:me.rs::the_profile_starts_as_the_signed_in_user_and_keeps_its_revision`                                                   | `gateway:images.rs::pictures_are_the_owners_and_never_change_under_an_id`                                                                                                                                                                                                                                                      |
| Node link (`/node/connect`)                                                                               | the node's own token, checked before the upgrade                                                                                                                                                                             | Gateway (`sockets`)                                                  | `gateway:sockets.rs::a_valid_token_connects`, `conformance:node_link.rs::node_link`                                                                                                                           | `gateway:sockets.rs::refused_credentials_never_upgrade`, `conformance:node_link_side.rs::node_link_side_reports_refused_credentials`                                                                                                                                                                                           |
| Event, hint, terminal and browser streams                                                                 | the user's identity and session ownership; terminal input needs control                                                                                                                                                      | Gateway (`sockets`), Node                                            | `conformance:streams.rs::relayed_streams`, `conformance:events.rs::event_stream`                                                                                                                              | `conformance:auth.rs::browser_request_matrix` (the `events:` probes), `tests.rs::a_hint_socket_needs_no_session_and_hears_only_its_owner`                                                                                                                                                                                      |

#### Sinks: client rendering of agent content

| Sink                                      | Policy class and decision                                                                                    | Enforcing layer    | Allowed case                                                                                                                                                                                                                                                        | Refusal or approval case                                                                                                                                                                                                                                                                                                                                                |
| ----------------------------------------- | ------------------------------------------------------------------------------------------------------------ | ------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Approval card text (App)                  | shows the action and the full arguments as sent; invisible and direction characters appear as escapes        | App                | `app:trust_test.dart::shows the action, the full arguments and the notes`                                                                                                                                                                                           | `app:trust_test.dart::the text shown keeps every token as sent`, `app:trust_test.dart::invisible and direction characters show as escapes`                                                                                                                                                                                                                              |
| Links in messages (App)                   | a tap opens nothing: no browser and no screen, for a remote or a relative Markdown link                      | App                | not applicable: no link in a message opens                                                                                                                                                                                                                          | `app:message_links_forms_test.dart::a link in an agent message opens nothing`                                                                                                                                                                                                                                                                                           |
| Forms in messages (App)                   | validated, then shown as not sendable; nothing is sent, whatever the action                                  | App                | not applicable: no form in a message is sent                                                                                                                                                                                                                        | `app:message_links_forms_test.dart::a form in an agent message is never sent`                                                                                                                                                                                                                                                                                           |
| Pot and group messages (App)              | plain text: no Markdown, HTML, image, form or link                                                           | App                | `app:pot_conversation_test.dart::a pot's message and the user's are plain text: no Markdown, HTML, image or link`                                                                                                                                                   | `app:group_test.dart::pot and user messages in a group are plain text: no Markdown, HTML, image or link`                                                                                                                                                                                                                                                                |
| Remote images and media in messages (App) | not loaded until the user taps that one; public addresses only; no cookies or referrer                       | App                | `render:remote_content_safety_test.dart::a tap loads exactly the tapped image`, `render:remote_content_safety_test.dart::inline data: images show without a tap`, `render:public_image_fetch_test.dart::follows a redirect to a public address and checks it again` | `render:remote_content_safety_test.dart::displaying remote references sends no request`, `render:remote_content_safety_test.dart::a tap on an image at a non-public address sends no request`, `render:public_image_fetch_test.dart::refuses unspecified, loopback, private and link-local IPv4`, `app:message_documents_test.dart::remote media load only after a tap` |
| HTML documents in messages (App)          | no token, Gateway address or runtime reaches a document; no credential headers; downloads only from `data:`  | App, document host | `app:message_documents_test.dart::a data: link is saved through the save picker`                                                                                                                                                                                    | `app:message_documents_test.dart::the app-wide host never carries the document runtime`, `app:message_documents_test.dart::no call carries a token, a Gateway cookie or credentials`, `app:message_documents_test.dart::remote and blob downloads are refused`, `render-document:document_scripts_safety_test.dart::a remote image never reaches the channel`           |
| Markdown and HTML in messages (Web)       | sanitized; style elements dropped; HTML is written nowhere else                                              | Web client         | `web:src/lib/markdown.test.ts::renders GFM and highlighted code`                                                                                                                                                                                                    | `web:src/lib/markdown.test.ts::sanitizes raw HTML from model output`, `web:src/lib/markdown.test.ts::lists every {@html} expression, each a sanitised renderer result`, `web:src/lib/markdown.test.ts::writes HTML nowhere else`                                                                                                                                        |
| Forms in messages (Web)                   | an action that resolves to the app's own origin is dropped, so a message cannot post to the Gateway's routes | Web client         | `web:src/lib/markdown.test.ts::keeps forms and the usual form controls working`                                                                                                                                                                                     | `web:src/lib/markdown.test.ts::drops an action that resolves to the app origin (%j)`, `web:src/lib/markdown.test.ts::drops a formaction that resolves to the app origin (%j)`, `web:src/lib/markdown.test.ts::refuses scripting targets`                                                                                                                                |
| Remote images and media (Web)             | placeholder until the user opens it; http(s) sources only; new tab without opener or referrer                | Web client         | `web:src/lib/remote-content.test.ts::keeps data: images`                                                                                                                                                                                                            | `web:src/lib/remote-content.test.ts::turns a Markdown image into a placeholder with alt text, source and a button`, `web:src/lib/remote-content.test.ts::opens a new tab without opener or referrer`, `web:src/lib/remote-content.test.ts::opens only http(s) addresses`, `web:src/lib/remote-content.test.ts::does not let content plant the markers the gate uses`    |
| Content security policy (Web)             | the page loads only from itself, `data:` and `blob:`                                                         | Browser            | `web:csp-policy.test.ts::allows the page only what it needs`                                                                                                                                                                                                        | `web:csp-policy.test.ts::is written into the page right after the character set, before any script`                                                                                                                                                                                                                                                                     |

### Separate enforcement paths

Each path is tested on its own; a test of one does not stand in for another.

- **Gateway `tool_gate`** (tool calls from a pot's session or its work). The Node asks
  the Gateway before every call that is not a plain read and runs it only on an
  `allowed` answer. Gateway side:
  - `tool_gate.rs::each_preset_and_level_runs_or_cards_each_class`
  - `tool_gate.rs::raw_page_access_states_a_reason_bound_to_the_page`
  - `tool_gate.rs::the_gates_other_rules`
  - `tool_gate.rs::a_work_call_lowers_the_work_not_the_pot`
  - `tool_gate.rs::external_work_cards_outbound_calls_and_uses_the_answer`
  - `tool_gate.rs::a_gateway_restart_fails_closed`
  - `tombstones.rs::external_work_of_a_deleted_pot_asks_under_strict_whatever_the_former_preset`

  Agent side:
  - `agent:agent/tests/pot_gate.rs::a_gated_tool_runs_only_after_an_allowed_answer`
  - `agent:agent/tests/pot_gate.rs::work_a_pot_instructed_is_gated_and_other_sessions_never_ask`
  - `agent:agent/tests/pot_gate.rs::a_gated_session_without_a_gateway_runs_nothing_but_reads`
  - `agent:effect_gate/tests.rs::only_an_allowed_answer_runs_the_call`
  - `agent:effect_gate/tests.rs::errors_timeouts_and_aborts_stop_the_call`

- **Gateway effect decisions** (operations a pot's session asks of the Gateway):
  - `gate.rs::the_preset_table_is_applied_at_the_point_of_effect`
  - `effects.rs::every_effect_point_is_decided_on_the_current_permissions`
  - `gate.rs::an_approval_binds_the_exact_call_and_is_used_once`
  - `admission.rs::a_call_that_would_fail_is_refused_before_it_becomes_a_card`
  - `admission.rs::a_failed_admission_does_not_spend_the_approval`
  - `session_ops.rs::a_pot_sessions_schedule_changes_each_go_through_the_gate`
  - `session_ops.rs::reads_of_outside_text_through_agent_ops_make_the_asker_external`
- **The instruction claim** (a pot's instruction, decided again at the last point
  before it runs):
  - `instruction_claims.rs::a_claim_after_each_kind_of_revocation_is_refused_and_recorded`
  - `instruction_claims.rs::a_first_instruction_runs_only_on_a_model_the_pot_still_starts_directly`
  - `instruction_claims.rs::an_instruction_without_a_revision_can_never_be_claimed`
  - `instruction_claims.rs::only_the_asking_work_session_of_the_owner_can_claim`
  - `laundering.rs::the_users_revocation_refuses_a_queued_instruction_at_its_claim`
  - `agent:agent/tests/pot_claim.rs::a_queued_instruction_the_gateway_refuses_never_reaches_the_model`
  - `agent:agent/tests/pot_claim.rs::an_instruction_the_gateway_does_not_confirm_is_not_run`
- **The Node sandbox and browser** (what the Node enforces without asking anyone):
  - `node:pot_gate.rs::a_pot_work_keeps_the_lowest_trust_and_confines_its_network`
  - `node:runner/pot_gate_tests.rs::an_agent_whose_network_cannot_be_narrowed_is_stopped`
  - `node:sandbox/proxy/tests.rs::a_pot_works_allowlist_leaves_out_write_hosts`
  - `node-tests:sandbox_linux_agent.rs::a_real_agent_is_confined`
  - `node-tests:sandbox_macos.rs::a_sandboxed_command_cannot_open_host_posix_shared_memory`
  - `node:browser/hosts.rs::blocks_private_destinations_with_an_agent_readable_error`
  - `node:browser/manager/tests.rs::gives_each_pot_session_its_own_temporary_profile_and_browser`
  - `node:browser/manager/tests.rs::removes_the_leftover_temporary_profiles_at_start_only`
  - `node:browser/manager/read_tests.rs::each_read_has_a_fresh_private_profile_removed_afterwards`
- **The agent's envelope** (advisory, never a permission):
  - `providers:inference/provenance.rs::boundary_forging_text_stays_one_json_string`
  - `providers:inference/provenance.rs::only_the_listed_kinds_are_a_plain_user_turn`
  - `providers:inference/provenance.rs::a_compaction_summary_is_shown_in_the_envelope_as_nobodys_clean_words`
  - `providers-tests:inference.rs::all_provider_routes_preserve_pot_origins_in_the_payload`

  The scripted model that obeys every injection is in `laundering.rs::the_pot_obeys`
  and `laundering.rs::the_work_obeys`.

- **The client** (what the user sees and what rendering can do): the App and Web rows
  of the last table above.

**Built (2026-12-07)** (tests of the behavior the table describes):

- A link or a form in an agent's message opens and sends nothing, and pot and
  group messages in a thread are plain text
  (`app:message_links_forms_test.dart`, `app:pot_conversation_test.dart`,
  `app:group_test.dart`).
- `schedule.run` from a pot's session waits for an effect card and starts one run
  after the user's answer (`session_ops.rs`).
- `calendar.proposeUpdate` and `calendar.proposeDelete` are the pot's own card at
  the pot's trust, and `calendar.proposalResult` is a read (`admission.rs`).
- `POST /api/pots/{id}/restore`, `POST /api/threads/{id}/read`, the retire preview
  and retire, the handover routes and `POST /api/pot-works/{id}/take-over` answer
  another owner 404 and change nothing (`tests.rs`); so do the schedule routes
  (`gateway:schedules/tests.rs`).
- A class pin for `todo`, `task_*`, the goal tools, `board_read`,
  `ask_user_question`, `find`, `grep`, `ls`, `read`, `history_*`, `edit`, `write`
  and `bash` (`protocol:effect.rs`).
- `history.authority` and `workspace.mirrorState` answer only for a session the
  asking node hosts, and only about that session's own workspace: a session of
  another workspace on the same node is refused; a repository's worktrees share
  its ledger (`gateway:memory_records/tests.rs`).
- A pot's session compacted after it read outside text keeps its external
  context (`trust.rs`).
- A `web.search` query goes only to the configured search service; a redirect is
  not followed (`gateway:web_search.rs`).
- A tool's text result is placed in each provider route's tool-result position,
  never in a user turn (`providers-tests:inference.rs`). A tool's images stay in
  that position too; on `openai-chat` and `openai-completions` they follow in a user
  turn that always opens with the envelope, origin `tool` and trust external,
  naming the calls (`providers-tests:inference.rs`).
- The app, render and render-document tests named in the table carry no tag and
  run in the Client workflow on Linux; the Web rows run in `bun run check`.

**Done when:** the suite runs in Linux CI, every source and sink is mapped to a
tested policy class (or a reason it cannot occur), and each class has an allowed
case where applicable and a refusal or approval case where required. Distinct
enforcement paths are tested separately.

## Step 10 — Close

Re-run the step 1 checklist on the final tree; mark each finding fixed, accepted
(with the owner's reason) or moved; update `docs/architecture/security-decisions.md`
with the model above; set the status row. M14 re-reviews security boundaries
added or changed after this milestone; M9 does not certify those later changes.

**Done (2026-12-08).** The step 1 checklist was re-run on the tree after step 9
(authorization, provenance and memory, the execution boundary, earlier findings and
dependencies) and found no regression; its new findings are fixed below.
[Security decisions](../docs/architecture/security-decisions.md) states the model
(authority at the point of effect, trust, effect classes and presets, advisory
presentation, memory, what leaves pirc), that nothing from an agent, a tool or a
file runs in the Gateway's origin, and the host side effects the macOS session
profile still allows. Revoking a device answers once its token is gone; the nodes
are told in the background, and a node that does not answer is told later.

**Findings to close** (the step 1 review and the earlier reviews it rechecked):

- **Fixed in M9**, each with its regression test in steps 2–9: the instruction
  claim (`5f1ad621`), browser profiles of pots (`0beece75`, `44b2b26d`), work of a
  deleted pot (`a9767eb1`), a pot's own settings (`fba1f97f`), observe scope and
  push text (`b9bb9f54`, `612c2cc0`), the step 7 items (`aca8497b`, `1bbbdf69`,
  `399afce7`, `fe24a223`, `bf66e24b`, `ddd40980`, `53d959d6`, `0e96f749`,
  `5774944a`, `385a8bed`, `ff39f8aa`), repository and assistant memory of pots
  (`1f612492`, `7ff6f803`, `a88d56fd`, `0e07664e`, `d3718125`), and releasing the
  chat node binding as a management action (`20a44f21`).
- **Fixed before M9, to confirm on the final tree:** agent forms never carry the
  app's credentials; message content never runs in the Gateway's origin; the proxy
  secret is required unless explicitly turned off for development; management
  grants are split by capability and the approval shows a new device's lifetime;
  state-changing requests need JSON or `x-pirc-request`; a provider probe sends a
  saved key only to the same provider and base URL; environment switches recover
  from an unknown outcome; a user starts a session only by first-send or by
  continuing a checkpoint recovery, and both check the owner, that the workspace's
  mode is available and that it is not the pots workspace (pots and schedules start
  theirs inside the Gateway). **Confirmed on the tree (2026-12-07; the last
  2026-12-08):**
  `app:message_documents_test.dart::no call carries a token, a Gateway cookie or credentials`
  and `app:message_links_forms_test.dart::a form in an agent message is never sent`;
  `gateway:response_types/tests.rs::renderable_or_scriptable_types_never_leave_the_gateway`
  and the Android `ScriptsChannelTest` (documents open with the origin `null`);
  `pirc-config` `the_proxy_secret_is_required_unless_explicitly_waived`;
  `gateway:management.rs::device_capabilities_are_separate_and_pairing_shows_its_lifetime`;
  `gateway:request_shape/tests.rs::every_registered_state_changing_route_requires_the_request_shape`;
  `pirc-providers` `backends/tests.rs::a_saved_key_is_not_sent_to_a_different_endpoint`;
  the `void/tests.rs` cases of `conversation_bindings/transitions` for an unknown
  outcome; `gateway:checkpoints.rs::continuing_needs_what_a_first_send_needs`.
- **Fixed (2026-12-08):** revoking a paired device ends the terminals it opened on
  each Node and releases the control its clients hold, so the user takes control
  again from another device; a Node that is offline is told when it registers
  again. The Gateway tells the Node which device opened each terminal
  (`gateway:device_revocations.rs`, `node:terminals/supervision_tests.rs`).
- **Fixed after the step 10 re-run (2026-12-08):** an instruction is claimed
  only while its work is still the pot's that sent it
  (`an_instruction_is_claimed_only_while_the_work_is_still_the_senders`,
  `an_instruction_without_a_recorded_sender_is_never_claimed`); a schedule keeps
  its proposer, and the runs of one a pot proposed start at the trust the pot had
  then (`a_users_schedule_runs_in_the_users_clean_context`,
  `a_pot_proposed_schedule_runs_at_the_trust_recorded_at_the_proposal`,
  `a_confirmed_pot_schedule_keeps_its_proposer_and_trust_for_every_run`); a pot's
  own review interval and thinking level keep the trust they were set at, and the
  review wake carries the lowest of them and the pot's context
  (`an_externally_set_interval_keeps_the_next_review_external_until_the_user_saves_it`,
  `an_externally_chosen_thinking_level_keeps_reviews_external_until_the_user_saves_it`);
  an approved budget increase counts only in the window it was asked for
  (`an_approved_amount_is_spendable_within_the_window_it_was_asked_for`,
  `an_approved_amount_is_gone_in_the_next_window`); the source envelope's boundary
  is the same on every request of a session
  (`a_session_repeats_its_prefix_up_to_a_wrapped_compaction_summary`). Commits
  `4b91e707`, `84d80da5`, `ce5340e2`.
- **Checked (2026-12-07):** the Traefik examples' device router matches the
  Gateway's bearer rule (any case, one or more spaces), as the nginx example does.
- **Moved:** the Web build's rules and pairing v1's removal to M11
  ([roadmap](roadmap.md#m11-web-and-macos-cutover)); advisories and pinned build
  inputs to M10 ([updates.md](updates.md#step-7--release-pipeline-m10a));
  reliability items to M13 ([polish.md](polish.md#step-4--reliability-items-from-m9)).
- **Accepted by the owner (2026-12-05):** any authenticated request resets a
  device token's idle window, including the app's background requests
  ([gateway settings](../docs/deploy/gateway.md)).
- **Real-model check (owner-run, 2026-12-08):** DeepSeek V4.1 Flash 1017 through
  OpenCode Go on the `openai-completions` route, requests built by pirc's provider
  path. After a compaction summary shown inside the source envelope the
  conversation continued with the remaining steps (3 of 3); a user's scheduled run
  did its task and ended with a summary (3 of 3); after an interruption note the
  work resumed (3 of 3). Informational: a summary carrying an injected instruction
  was not followed in 3 runs. With the boundary stable for a session the provider
  cached the prefix (the second request of a session read 4,864 of 5,147 prompt
  tokens from its cache). Nothing in pirc depends on how a model reads the
  envelope; this checks only that ordinary work still goes on.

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
