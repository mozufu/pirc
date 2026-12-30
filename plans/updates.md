# M10 Versions and updates

[Open work](README.md) · [Roadmap](roadmap.md) · [Releasing](../docs/development/releasing.md)

Goal: every client and server knows which versions work together and which versions
have known problems, tells the user in plain words with a link to the matching
GitHub release, and the Gateway and its nodes can update themselves after the user
agrees, without losing state or a reply in progress.

**Delivery order.** M10A (steps 0–4, then 7) provides release information from
GitHub, advisories, manual update guidance and the migration/backup foundations.
It is accepted independently and exposes no install action. M10B (steps 5–6) adds
graceful replacement for supported installations after M10A passes. It is not
accepted until the failure and recovery cases below pass. M11 completes the
production Web service and phone pairing on Compose.

Examples of what the user sees (illustrative versions, not releases):

- App: "This app version still works with your server, but it has a known problem:
  the conversation screen can stutter. Version 0.12.1 fixes it." with **View release**.
- Server: "Your server version has a security problem in the agent sandbox. Update
  to 0.12.2 as soon as possible." with **View release** in M10A, or **Update now**
  for an eligible installation in M10B.
- After an update: "Server updated to 0.12.2. Data was kept." in Activity and
  as a notification.

## Decisions (owner, 2026-11-28)

- **Release information comes only from the repository's GitHub, over HTTPS (P22).**
  The fixed URLs are compiled into the Gateway and the updaters: the release index
  on `main` and the assets of each version's GitHub Release. Links shown to the
  user are only ever under `https://github.com/mozufu/pirc/releases/`; anything
  else in the data is refused. Clients take the information from their own Gateway,
  which is the user's server; they do not fetch or verify it themselves.
- **M10B adds graceful replacement (P23):** stop taking new work, let replies in
  progress finish, back up, replace the binaries, restart, restore on failure,
  report. There is no in-process hot swap. M10A ships only advisories and manual
  guidance.
- **No pirc-managed signing keys (P28).** pirc does not run its own signing keys,
  key rotation or revocation. Release integrity rests on three things:
  - **Immutable releases.** The repository has GitHub immutable releases enabled,
    so a published release's assets and tag cannot be changed; GitHub attaches a
    signed release attestation listing the tag, commit and assets.
  - **Checks by the updater.** Before installing, the updater fetches the release
    from GitHub itself, requires it to be immutable, checks every asset's digest
    from the GitHub API and every download's size and SHA-256 against the release's
    own `pirc-release.json`, all over HTTPS. It does not verify the release
    attestation (P54).
  - **A waiting period.** An update runs unattended only after the release has
    been public for 48 hours (24 hours when it fixes a `security` advisory),
    counted from the `published_at` that the GitHub Releases API reports, never
    from the index. An advisory shortens the wait when it affects what the updater
    counts: the Gateway, the chat node, coding nodes (connected or not, since the
    updater updates them too; owner, 2026-12-24) and the Web app a Compose install
    serves. A Gateway whose updates the updater carries out offers the same wait. A
    release
    that should not have been published can be withdrawn in that time. Within it, the owner can still choose **Update now** from About
    after a warning (P54, step 6).

  What this does not cover: someone who controls the owner's GitHub account can
  publish a normal-looking release. The waiting period and the owner's consent
  are the remaining checks, as with a manual download. Securing the GitHub account
  is the owner's (passkeys are in use) and is not part of this plan.

## Decisions (owner, 2026-12-08)

- **One schema baseline at 0.11.0 (P50).** When 0.11.0 is released, each database's
  schema file and every step before it become one baseline at the 0.11.0 schema
  numbers, and the older step files are removed: no installation carries data into
  0.11.0 (P5). Migrations after 0.11.0 start from that baseline.
- **Snapshots hold databases and state files (P51).** Node transcripts and uploads
  are only ever added to; a migration never rewrites or deletes them, so the
  pre-update snapshot does not copy them. A release whose migration must rewrite
  them says so in `pirc-release.json` (`rewrites`: `transcripts`, `uploads`), and
  that update's snapshot copies them too.
- **Pre-releases are opt-in (P52).** A Gateway setting **Also offer pre-releases**
  (default off) lets an installation be offered versions GitHub marks as
  pre-releases (for example `0.12.0-rc.1`). With it off, they are never offered.
- **Release versions carry an optional stage (P56).** `MAJOR.MINOR.PATCH` or
  `MAJOR.MINOR.PATCH-dev.N`, `-alpha.N`, `-beta.N`, `-rc.N`, nothing else. A staged
  version is a pre-release and a stable one is not, by that rule alone: GitHub's
  `prerelease` flag (release CI creates the draft with `--prerelease`) and the index's
  `prerelease` field are both derived from the version.
- **A Chromium below the release's minimum is not started (P53).** The node keeps
  working, but its browser tools fail with the reason and About shows it; `web_read`
  and `web_search` do not use that browser and are unaffected.

- **No attestation check; the waiting period holds unattended updates (P54).**
  The step 0c spike showed GitHub's release attestation can be verified in Rust,
  but it adds about 1.1 MB, a pre-1.0 dependency and a second trust root (GitHub's
  TUF root, whose certificates rotate about every six months) that could block a
  security update, and it does not help against a compromised owner account. The
  updater relies on immutable releases, the API's asset digests, HTTPS and SHA-256;
  `gh release verify <tag>` stays a manual check in the guide. It trusts no field
  that stays editable after publishing (title, notes, the latest flag; `prerelease`
  only as the consistency check of P52). Release tags are lightweight. The waiting
  period applies to **Update when idle**; **Update now** inside it shows how long
  ago the release was published and needs an extra confirmation.

## Decisions (owner, 2026-12-09)

- **The chat node joins the Compose file (P55).** The step 5a spike
  ([docker-spike.md](docker-spike.md)) showed the agent sandbox and Chromium's
  renderer sandbox passing their native tests in a container on Linux x86_64 and
  arm64, with rootful and rootless Docker and Podman. The `chat` service runs with
  the measured settings: Docker's default seccomp profile plus `clone`, `unshare`,
  `mount`, `umount2`, `pivot_root` and `chroot`; an unmasked `/proc`; a fixed
  non-root user with `no-new-privileges`, all capabilities dropped and a read-only
  root file system; and `pirc-bwrap` where the host has AppArmor. On Ubuntu 24.04
  as installed, rootful Docker needs that profile loaded on the host before the
  container starts, so the install has a host step for it.

## Version model (existing, kept)

- Product version: one release version for all parts (`package.json`; the form,
  its stages and their order are in P56 and
  [Versioning and releases](../docs/development/releasing.md)).
- Client API: `API_VERSION` in `crates/pirc-gateway/src/capabilities.rs`; a client
  with another API version gets `426 client_upgrade_required`. A matching API
  makes a client eligible to connect; it is not an upgrade decision.
- Node protocol: `NODE_PROTOCOL_VERSION` in `crates/pirc-protocol/src/lib.rs`;
  Gateway and nodes move together when it changes.
- **Update eligibility** additionally checks the installed components and
  platform artifacts, the target Gateway/Node protocol, the installed schema
  and an explicitly supported migration path for each component. A target schema
  number alone cannot establish that path. Installed state comes from the local
  process or its updater, not only from a version reported by another host.

## Release information

Two kinds of document, both JSON, both read only over HTTPS from fixed URLs:

- **The release index**, `release/index.json` on `main`, fetched from
  `https://raw.githubusercontent.com/mozufu/pirc/main/release/index.json`. It holds
  what changes after a release: each version's status and the advisories. Changes go
  through ordinary commits, so they have public history.
- **One release file per version**, `pirc-release.json`, an asset of that version's
  immutable GitHub Release. It holds what is fixed at release time: API version,
  node protocol, supported migration paths and every asset with its size and SHA-256,
  image digests included. Like every asset, it cannot change once the release is
  published.

Release index (example):

```json
{
  "format": 1,
  "updatedAt": "2026-12-20T08:00:00Z",
  "releases": [
    {
      "version": "0.12.2",
      "tag": "v0.12.2",
      "publishedAt": "2026-12-20T07:40:00Z",
      "status": "supported",
      "prerelease": false,
      "summary": { "en": "…", "zh-TW": "…" }
    }
  ],
  "advisories": [
    {
      "id": "PIRC-2026-0003",
      "kind": "security",
      "severity": "high",
      "components": ["node"],
      "affected": [{ "from": "0.11.0", "before": "0.12.2" }],
      "fixedIn": "0.12.2",
      "publishedAt": "2026-12-20T07:40:00Z",
      "title": { "en": "…", "zh-TW": "…" },
      "summary": { "en": "…", "zh-TW": "…" },
      "action": "update_now",
      "state": "active"
    }
  ]
}
```

Release file (example):

```json
{
  "format": 1,
  "version": "0.12.2",
  "tag": "v0.12.2",
  "commit": "…",
  "url": "https://github.com/mozufu/pirc/releases/tag/v0.12.2",
  "apiVersion": 2,
  "nodeProtocol": 17,
  "schema": {
    "gateway": { "target": 1121, "from": [1120, 1121] },
    "node": { "target": 2102, "from": [2101, 2102] }
  },
  "rewrites": [],
  "chromiumMinimum": "131.0.6778.0",
  "assets": [
    {
      "name": "pirc-v0.12.2-darwin-arm64.tar.gz",
      "platform": "macos-arm64",
      "sha256": "…",
      "size": 12345678
    }
  ],
  "images": [
    { "name": "ghcr.io/mozufu/pirc-gateway", "digest": "sha256:…" },
    { "name": "ghcr.io/mozufu/pirc-node", "digest": "sha256:…" }
  ]
}
```

- `kind`: `security`, `bug`, `performance`, `compatibility`. `severity`: `info`, `low`,
  `medium`, `high`, `critical`. `components`: `gateway`, `node`, `chat`, `app-android`,
  `app-web`, `app-macos`. `action`: `none`, `update`, `update_now`, `workaround`
  (with `workaround` text). `state` of an advisory: `active` or `retracted`; an
  advisory is never deleted from the index, only retracted. `status` of a release:
  `supported`, `deprecated`, `withdrawn`. A withdrawn release is never offered. An
  update to it that has not started draining stops; one that has started draining
  follows step 6: it finishes the same plan or rolls back every changed host, shows
  `recovery_required` when an outcome is unknown, and never leaves mixed versions.
- **Consistency.** A version is offered only when the index lists it as
  `supported` or `deprecated`, its release exists and is immutable, the release
  file's `version`, `tag` and `url` match the index entry, and the index
  `publishedAt` equals the release's `published_at` from the GitHub API. A mismatch
  refuses that version. A version lower than the installed one is never offered.
- **Images (P47).** The parser accepts any `images` list, empty included; it cannot
  know which images a release should have. A Compose updater refuses a release whose
  file lacks a digest for any service it actually runs in its registered project.
  Native installs ignore `images`. Whether a release must publish images is checked
  by release CI (step 7), not by clients.
- **Index rollback.** The Gateway keeps the highest `updatedAt` it has accepted and
  every advisory it has seen. An index with a lower `updatedAt` is ignored, and an
  advisory missing from a newer index stays shown until the index marks it
  `retracted`.
- **Failures.** A fetch or parse failure is shown as "could not check" with the
  time of the last good check; the last good data stays visible for display, marked
  stale after 7 days, and never shown as "up to date". Install offers need a
  successful check within the last 24 hours; checks run every 12 hours, so one
  failed check does not hide an offer.
- Advisory text says what is affected and what to do, never how to exploit it.
- **The browser pirc drives.** Native installs use the host's Chromium; pirc does
  not ship it. When that Chromium has a bug known to be exploited, the owner adds a
  `security` advisory for `node` with `action: workaround`, whose `affected` covers
  every supported version (the fix is outside pirc) and whose text says which
  Chromium version to update to. A Docker image that bundles Chromium gets a release
  with a new image instead. This is how M9 step 6 trade-off 1 is kept accepted.
- **Versions and ranges (P56).** A version is `MAJOR.MINOR.PATCH`, optionally
  followed by `-dev.N`, `-alpha.N`, `-beta.N` or `-rc.N` (`N` a positive integer
  without leading zeros). Anything else is refused: another stage text, `-dev`,
  `-dev.0`, `-dev.01`, `-rc.1.2`, build metadata (`+x`), a leading `v`. Precedence
  compares `MAJOR.MINOR.PATCH` numerically, then a release is newer than any staged
  version of the same numbers, then the stage (`dev` < `alpha` < `beta` < `rc`, an
  explicit order that plain SemVer, which sorts identifiers alphabetically, would not
  give) and `N` numerically: `0.11.0-dev.128` < `0.11.0-alpha.1` < `0.11.0-beta.1` <
  `0.11.0-rc.1` < `0.11.0`. Rust, Dart and the scripts implement exactly this and read
  the same cases. `affected` is a list of ranges;
  each has an optional `from` (included) and an optional `before` (excluded), and a
  version is affected when it falls in any of them. Ranges are compared by precedence
  alone, so a pre-release inside a range is affected. There is no range syntax to
  parse, so Rust and Dart cannot disagree on it.
- **Pre-releases (P52, P56).** An index entry's `prerelease` must equal GitHub's
  `prerelease` flag for that release, or the version is refused; it must also be true
  exactly when the version has a stage, or the index is refused (`add-release` takes
  the value from the version and refuses a release whose GitHub flag differs). With **Also offer
  pre-releases** off, an installation is offered only stable versions; an
  installation already on a pre-release is offered the next stable version at or
  above it. With it on, pre-releases newer than the installed version are offered
  too. Waiting periods, withdrawals and advisories apply to them the same way.
- Strings come in English and Traditional Chinese; clients fall back to English.

## Step 0 — Formats, parser and the attestation spike

- **0a Formats.** Rust types and parsing in a new crate `crates/pirc-release-info`
  (no network access; used by the Gateway and later the updater), version precedence
  (P56) and range matching, the URL rule and the consistency
  rule. **Forward compatibility (P43):** every installed Gateway, old ones included,
  reads the same `release/index.json`, and old versions are the ones that most need
  an advisory. So the index parser ignores unknown fields and unknown values: an
  unknown `kind` is shown as a general notice, an unknown `action` counts as
  `update`, an unknown `components` value is not matched, and the page notes that
  some information needs a newer version. An advisory is never dropped because of
  an unknown field. `format` changes only for an incompatible change; then
  `index.json` stays at format 1 and keeps being maintained, and the new format is
  published beside it as `index.v2.json`. The immutable `pirc-release.json` is parsed
  strictly (`deny_unknown_fields`); it is read only for versions newer than the
  reader, which can carry a new `format` the reader refuses. Dart parsing in
  `packages/pirc_client` for the copy the Gateway relays. Shared fixtures in
  `fixtures/release-info/`: valid, foreign URL, index and release file that
  disagree, `publishedAt` different from the API value, withdrawn, retracted
  advisory, older index, lower version, empty `images` (accepted by the parser,
  refused by a Compose updater running images), unknown index fields and values
  (accepted and shown), unknown release-file fields (refused), stale data,
  pre-releases (offered only with the setting on; a `prerelease` that disagrees with
  GitHub is refused; an installed pre-release is offered the next stable version) and
  ranges with only `from` or only `before`.
- **0b Validation script (P45).** `scripts/release-info.ts` edits the index only
  through its commands, `add-release <tag>` (P39), `add-advisory`,
  `retract-advisory` and `withdraw`, and each command validates the whole index
  before writing it and writes nothing when it is invalid. `release-info.ts check`
  validates `release/index.json` (and a given release file); the Working rules
  require it before pushing any index change, and CI runs it after the push as a
  warning. Nothing stops a malformed index pushed by hand from reaching `main`; the
  real guard is that every Gateway validates the index itself and keeps its last
  good copy, so a malformed index only shows "could not check". Neither check
  catches a valid but wrong advisory or status; the owner reviews each index edit.
- **0c Spike: verifying the release attestation (done 2026-12-08; P54: not
  adopted).** GitHub signs immutable releases
  with an attestation in the Sigstore bundle format. Measure whether the updater
  can verify it in Rust (the `sigstore` crate or a small verifier for this one
  bundle type): binary size, the trust root it needs and how that root is updated,
  offline behavior, and how it fails. The `gh` CLI is not a runtime dependency.
  Also confirm the API fields the updater relies on (the release's immutable flag,
  asset digests). Outcome: either the updater verifies the attestation (repository,
  tag, commit and the digest of `pirc-release.json`), or it relies on immutable
  releases, HTTPS and SHA-256 alone. The owner chooses from the spike report;
  M10B depends on it, M10A does not.

**Done when:** Rust and Dart pass the same fixtures; the script refuses each bad
fixture; the spike report is accepted.

## Step 1 — Gateway checks for updates (done 2026-12-08)

- Setting **Check automatically** (default on; interval 12 hours; a **Check now**
  button that reads GitHub once also while the setting is off, P58). The Gateway fetches the release index and, for each version newer than
  its own, that release's `pirc-release.json`; validates them (step 0); and stores
  the accepted data and the check time. Requests are plain GETs with a generic user
  agent and send nothing about the installation.
- `GET /api/updates`: the accepted index and release files, the Gateway's own version,
  API version, node protocol, the versions of connected nodes, the install kind
  (step 6), the last check time and result, and for each newer version when its
  waiting period ends. A hint (`updates=1`) tells clients when it changes. The route
  needs the same device authentication as every other route; only the API version
  check is waived, so a client too old for the API can still learn which release
  to install.
- **What each host reports.** The Gateway knows its own version, schema and install
  kind. A node sends its product version, role (`node` or `chat`), platform, schema
  number and install kind when it registers (node protocol 22); a node that does not
  is shown as "version unknown" and is never counted as up to date. A report that is
  missing a field, has a field of another type or is not an object is dropped the
  same way: the node still registers.
- **Install kind** is fixed when the binary is built (`PIRC_INSTALL_KIND` at compile
  time): `archive` for the release archives, `nix` for the Nix package, `docker` for
  the images, and `source` for any other build. M10A shows the manual steps for that
  kind ([Upgrades](../docs/deploy/upgrades.md)); `source` gets the general steps.
- **Requests to GitHub.** Each check makes one index request, one GitHub API request
  per newer version (immutable flag, `prerelease`, `published_at`) and one download
  per newer release file; unauthenticated API limits (60 an hour per address) leave
  ample room at one check every 12 hours plus **Check now**. **Check now** is limited
  to once a minute.
- The settings (**Check automatically**, **Also offer pre-releases**) are Gateway
  settings changed like the others; neither can install anything.
- **As built (2026-12-08).** `crates/pirc-gateway/src/updates/`; the route list is in
  [Gateway and node](../docs/development/gateway-and-node.md#api). The settings and
  **Check now** (`PATCH /api/updates/settings`, `POST /api/updates/check`) are open
  to every allowed user and paired device, since all allowed users are the owner and
  neither can install anything. Tests reach a local stand-in for GitHub through
  `PIRC_UPDATES_GITHUB_BASE`, which the Gateway accepts only as
  `http://127.0.0.1:<port>` or `http://[::1]:<port>` (owner, 2026-12-08); the
  conformance cluster points it at a closed port, so no test reaches GitHub. The
  user agent is the fixed `pirc-update-check`; redirects are followed only to
  GitHub's hosts over HTTPS; a check looks up at most 10 newer versions, stable ones
  first; the API's asset digest of `pirc-release.json` must match the download. A
  failed release lookup keeps that version's earlier facts and does not hold back the
  index; a failed check is tried again after an hour; an index dated more than a day
  ahead is refused. The host report rides on node protocol 22 as an optional field,
  so a node built before it is listed as "version unknown". A node whose Chromium changed while it stays connected sends the report again on a `heartbeat` frame (the optional `host` field; see P53). Platforms use the
  release asset names (`<os>-<arch>`, `macos-arm64`, `linux-x86_64`). The Nix package
  is built with `PIRC_INSTALL_KIND=nix`; the archive and Docker builds set theirs in
  step 7 and step 5.

**Done when:** conformance tests with a local test server cover accept, foreign URL,
disagreeing files, a backdated `publishedAt`, an older index, withdrawn, offline,
stale and a pre-release with the setting off and on; node registration records the
reported version and an old node shows as unknown; `/api/updates` refuses an unauthenticated request; no request leaks host
details.

## Step 2 — Clients show compatibility and advisories (done 2026-12-09)

- On start, on resume and on the `updates` hint, the client reads `/api/updates` and
  matches: its own version against advisories for its component; the Gateway's and
  each node's version against theirs; newer releases eligible for the client API.
  A client match does not enable a server install action.
- **Settings → About and updates**: this app's version, the server and node versions,
  each matching advisory, the newest release with its publish time and summary, and
  **View release** (opens the exact tag page in the browser).
- **Banner** on the Chat and Work tabs for `update_now` or severity `high`/`critical`;
  it can be hidden per advisory and comes back when a new advisory matches.
  During a release's waiting period it offers only **View release**, never an
  update.
- **On `426 client_upgrade_required`**: the client reads `/api/capabilities` and
  `/api/updates` (both exempt from the version check) and names the release whose API
  version matches the server, with its link, instead of a generic message.
- Android opens the release page; installing the APK stays the user's step in this
  milestone. Web reloads to get the bundle the server serves.
- M10A shows **View release** and manual instructions for the detected install
  kind. **Update now** and **Update when idle** appear only for an eligible
  M10B deployment with its updater available.

**Done when:** widget tests for each banner and the About page, goldens at four widths
in both languages; the `426` path is tested against a Gateway with another API
version.

- **As built (2026-12-09):**
  - The About page also holds the Gateway's **Check automatically** and **Also offer
    pre-releases** switches and **Check now** (owner, 2026-12-09).
  - **View release** opens the browser on Android and a new tab on Web. On macOS,
    or when no browser opens, it shows the address with **Copy** (owner,
    2026-12-09).
  - The manual steps are app text for `archive`, `nix`, `docker` and `source`, each
    followed by "Update the Gateway and every node together" (owner, 2026-12-09).
    Links stay under the repository's releases.
  - A release link is shown only for a version the index lists as supported or
    deprecated, and for a pre-release only while pre-releases are offered.
  - "Up to date" needs a good, current check, no offer, and this app and every
    node on the Gateway's version. Otherwise the page says not every part runs the
    same version. A node that reported no version never counts as the same.
  - A hidden banner is remembered per advisory ID on the device.
  - Release texts use `zh-TW` for any Chinese locale.
  - The newest offer says when its release file needs another client API version.
  - On `426` the app reads the Gateway's API version from `/api/capabilities`.
    For a newer Gateway it names the release of the Gateway's own version, which
    is the release whose API version the Gateway speaks. For an older Gateway it
    asks to update the Gateway to this app's version and links that release, since
    an older app often cannot be installed over a newer one. Without update
    information, or for a version the index does not offer, it keeps the generic
    message. Pairing keeps its own message. Web offers **Reload**.
  - `GET /api/capabilities` lists the `updates` feature.
  - The goldens cover the four widths in both languages, in the light theme. The
    zh-TW goldens use the system Arial Unicode font, in a test file of their own,
    because San Francisco has no Chinese glyphs.

## Step 3 — Schema migrations from the release on (done 2026-12-09)

P5 stays in force for the cutover from 0.10.x or earlier to **pirc 0.11.0**:
start with fresh state. From an installed 0.11.0 onward, updates keep data (P24).
Every Gateway and Node schema change after 0.11.0 ships numbered forward migrations
and a test against the previous supported release's database with fixture data.
Order: M10 builds the migration runner and the fixture harness; the 0.11.0 release
(M14) records its schema fixtures; the first schema change after 0.11.0 is the first
one tested against a real previous-release fixture. A skip-version update is offered
only if each installed schema has a verified path to the target; otherwise show
the required intermediate release or manual instructions. No implicit downgrade
migration; rollback restores the pre-update snapshot before writes resume.

**Today and at 0.11.0 (P50).** The Gateway already steps its schema forward one
number at a time (`crates/pirc-gateway/src/db.rs`, from 1100) with a test that a
stepped database equals a fresh one; the Node steps its latest changes and refuses
older or unknown databases (`crates/pirc-node/src/store/mod.rs`). M10 turns this into the runner every later
release uses: it refuses a database whose schema is newer than the binary (no
downgrade), refuses one older than the release's oldest supported `from`, and steps
each schema in its own transaction. At the 0.11.0 release (M14) the steps collapse
into one baseline per database, and `releasing.md` says how: the baseline is the
fresh schema at that number, the old step files are deleted, and the 0.11.0
fixtures are recorded from it.

**Done when:** the migration runner and the fixture harness exist for both databases
and migrate a synthetic older schema in tests; `releasing.md` lists the rule,
including recording the fixtures at each release.

- **As built (2026-12-09):**
  - `crates/pirc-migrations` runs both schemas, as described in
    `crates/pirc-gateway/src/db/schema.rs` and `crates/pirc-node/src/store/schema.rs`.
    It refuses a newer schema, one older than the oldest step, and tables without a
    version. Each step runs in its own `BEGIN IMMEDIATE` transaction with foreign keys
    off, and fails if it adds rows without their parent row. A failed step leaves the
    database at the version before it.
  - The fixture harness (`pirc_migrations::fixture`, feature `fixtures`, tests only)
    writes a database as SQL text and loads it back. It checks that the database a
    fixture steps up to has the schema of a new one, passes the integrity and
    foreign-key checks, and keeps every row's values and every `AUTOINCREMENT`
    counter. Both databases test it with a synthetic database at their oldest
    schema (1121 and 2102). `fixtures/schema/` holds the recorded fixtures, none
    yet; `releasing.md` has the rule, the 0.11.0 collapse and the recording commands.
  - Offers do not yet check that each installed schema has a path to the target:
    that comes with step 6, where updates are installed (owner, 2026-12-09).

## Step 4 — State bundle format (done 2026-12-09)

One format for the pre-update snapshot (this milestone) and for export
(M13 step 2). Import is later (P32).

- A directory or a `.pirc-bundle` archive (tar, zstd) with `bundle.json` at its root:
  format version, product version, schema numbers, creation time, kind (`snapshot`
  or `export`), the host role (`gateway`, `chat`, `node`) and one entry per part
  (path, SHA-256, size, whether it holds secrets).
- Parts: databases as SQLite backup copies and state files as files. Node
  transcripts and uploads are parts of an `export` bundle (M13); a `snapshot` holds
  them only for a release that declares it rewrites them (P51). A reader refuses a bundle whose hashes do not match or
  whose format it does not know.
- A `snapshot` bundle may hold secrets (provider settings, push keys, node tokens)
  and is written with owner-only permissions in the state directory; it never leaves
  the host. An `export` bundle (M13) never includes parts containing system
  credentials or any recovery snapshot, encrypted or not.

**Done when:** writer and reader for the Gateway and node state pass round-trip tests,
including a corrupted part and an unknown format.

- **As built (2026-12-09):**
  - `crates/pirc-bundle`, format 1. `BundleWriter` writes a bundle directory
    (directories `0700`, files `0600`, `bundle.json` last through a temporary name,
    so an unfinished directory is never a bundle). `Bundle::open` reads one; `pack`
    and `unpack` turn it into a `.pirc-bundle` archive and back (tar, GNU headers,
    zstd level 3, `bundle.json` first, no owner, time or mode in the entries). A
    reader refuses another format before it reads the rest of the manifest, and
    refuses a part that is missing, a link or of another size or SHA-256, and any
    file the manifest does not list.
  - Databases are copied with SQLite's backup API in one step, so the service may
    keep the database open; a database still busy after 5 s fails the snapshot
    instead of giving an empty copy. The copy is one file (`DELETE` journal mode),
    passes `quick_check`, and its `user_version` is the schema number.
  - `GatewayState::write_snapshot`: `gateway.sqlite` and the state files that exist
    (`backends/settings.json`, `vapid.json`, `local-node-token`), all marked secret.
    `NodeState::write_snapshot`: `node.sqlite` and `workspace-memory/`, plus
    `sessions/` and `uploads/` only when the target release rewrites them; pots'
    working files, browser profiles and the sandbox cache are not in it (owner,
    2026-12-09).
  - The writer reads its sources without following links and takes only regular
    files with one link, since an agent can write in its own session directory. An
    export refuses a part marked secret and the Gateway's credential part names.
    `unpack` reads only regular entries and GNU long names, within the caller's
    limits on total size and part count.
  - For step 6: where the snapshot directory lives; that a restore reads only the
    host's own snapshot directory, never an unpacked archive; and an error that
    names the file when a snapshot is refused (a link, or an upload left with two
    links by a crash).

## Step 5 — Docker install

A Docker Compose installation for an always-on Linux host, next to the Nix packaging
and the native archives (P31, P36). Coding nodes stay native: they need the user's
workspaces and toolchains, and on macOS the Seatbelt sandbox.

**What Docker is for (P36).** Docker is a way to install and update pirc, not a
security layer. The boundary around agents is the agent sandbox (bubblewrap on
Linux), the same as on a native install:

- The container is not counted as a boundary. No sandbox check is skipped or relaxed
  because a process runs in a container, and a container that cannot give the
  sandbox what it needs refuses to start agents (fail closed, as on any host).
- The usual container hygiene in 5b (non-root user, read-only root file system,
  pinned base images) is kept as good practice, not as part of the security model.
- Settings added so bubblewrap can run inside the container (5a) also widen what the
  container may do on the host, so they stay at what bubblewrap is measured to need.
- Docker does not update native installs; those use their own path (step 6).

**Linux hosts only.** Docker Desktop on macOS and Windows runs containers in a Linux
VM, where Seatbelt does not exist and bubblewrap depends on the VM's kernel and
settings, which pirc does not control or test. A Mac runs pirc from the native
archive; `docs/deploy/docker.md` says so on its first page.

**5a Spike (first).** Run the chat node with its agent sandbox inside a container and
record, per host (Linux x86_64 and arm64, Docker and rootless Docker, Podman):

- what bubblewrap needs (user namespaces, mounts, the network proxy) and the
  narrowest settings that give it: a seccomp profile that adds only what bubblewrap
  needs, an AppArmor profile, no `--privileged`, no added capabilities beyond what
  is measured to be required;
- whether Chromium can run under container-specific limits without weakening
  M9's native sandbox and browser invariants: its renderer sandbox must start, or
  the container has no browser (fail closed, M9 step 6). When it passes, the image
  joins the Linux CI browser probe;
- that a container without these settings still refuses to start agents (fail
  closed, as on any host).
- the pass mark: the agent sandbox tests that run on a native Linux host pass
  unchanged inside the container. A result that passes only with a weaker sandbox
  means the chat node stays native.
- the updater path (P46): the Compose CLI inside the updater image recreating one
  service from `pirc-images.env`, with rootful and rootless Docker.

Outcome: either the chat node joins the Compose file with the measured settings, or
the Compose file holds only the Gateway and the docs say to run the chat node
natively. The owner chooses from the spike's numbers.

- **Spike (done 2026-12-09):** the harness is in `deploy/docker/spike/` and the
  report in [docker-spike.md](docker-spike.md); the Linux runners are measured by
  `.github/workflows/docker-spike.yml`, run by hand. The owner chose the chat node
  in Compose (P55).

**5b Images.** `ghcr.io/mozufu/pirc-gateway` and `ghcr.io/mozufu/pirc-node` (chat
uses the `chat` subcommand), `linux/amd64` and `linux/arm64`, built by Release CI from
the tagged commit; base images pinned by digest; a non-root user; read-only root file
system; state only in named volumes (`/var/lib/pirc/gateway`, `/var/lib/pirc/chat`);
secrets through files (`*_FILE` variables), never baked in. The release file
(`pirc-release.json`) lists each image digest.

_Progress:_ the images and their CI are built; the owner turns on pushing them.

- **Secrets through files.** `<NAME>_FILE` is read for a fixed list,
  `pirc_config::FILE_SECRETS` (`PIRC_NODE_TOKENS`, `PIRC_NODE_TOKEN`,
  `PIRC_PROXY_SECRET`, `PIRC_VAPID_PRIVATE_KEY`, `EXA_API_KEY`), never for every
  name ending in `_FILE`. `Env::from_process` reads the files once, so every reader
  of the environment sees the same values; both configurations refuse to start
  when both forms are set or a file cannot be read. The node and the gateway
  register each file in the private-directory registry, so the sandbox closes it to
  agents wherever it is (a Compose secret under `/run/secrets` included; tested on
  macOS and in CI's native Linux sandbox job). Rules:
  [Secrets in files](../docs/deploy/secrets.md#secrets-in-files).
- **Images.** `deploy/docker/Containerfile`, targets `gateway` and `node`, context
  limited to the Rust workspace and `LICENSE` by `Containerfile.dockerignore`.
  Builder `rust:1.98.1-slim-trixie` and runtime `debian:trixie-slim`, both by digest
  (the same Debian release, so glibc matches); `RUSTUP_TOOLCHAIN` instead of
  `rust-toolchain.toml`, so no component is downloaded. The builder checks each
  binary's `--version` against the workspace version and collects the notices of
  every locked crate by the archives' rule. Both images: user 10001, `tini` as
  PID 1, `ca-certificates` (TLS roots come from the system), `HOME` and
  `PIRC_STATE_DIR` at `/var/lib/pirc/<gateway|chat>` (created 0700 for 10001, so a
  new named volume gets that owner and the root file system can be read-only),
  OCI labels. Gateway: `PIRC_HOST=0.0.0.0`, port 8787, about 190 MB. Node: `chat` by
  default, bubblewrap, Debian's Chromium (`PIRC_BROWSER_EXECUTABLE`; the build fails
  below `CHROMIUM_MINIMUM`), Liberation and Noto CJK fonts, git, curl, ssh; no
  ffmpeg (a browser recording then fails and says so); about 1.5 GB unpacked,
  mostly Chromium. Proxy trust and the proxy secret stay at their defaults; Compose
  sets them.
- **Smoke test** `deploy/docker/smoke.sh`: versions and user; the gateway on a fresh
  volume, read-only root, secrets as files, `/api/health` asked as the proxy asks;
  the chat node's sandbox ready under the P55 settings and refused under Docker's
  defaults with the node still running. Passed on OrbStack (arm64, not a supported
  host). The **Docker images** workflow (`docker.yml`, on changes under
  `deploy/docker/`, `Cargo.lock` or the workflow, and by hand) runs it on Ubuntu
  24.04 x86_64 with `apparmor-pirc-bwrap` loaded; passed there on 2026-12-11
  (Chromium 156). arm64 runs only in Release CI with images on.
- **Release CI.** On for every release from `0.11.0-dev.2` on (P67): a tag push
  builds them, and a run by hand unless its `images` input is off. Then
  `images` builds and smoke-tests on native x86_64 and arm64 runners and pushes
  `<version>-<arch>`; `images-index` joins them into `<version>`, checks both
  platforms and writes the index digests to `dist/ci/images.json`
  (`ghcr.io/mozufu/pirc-gateway`, `ghcr.io/mozufu/pirc-node`, the names of the
  `pirc-release-info` fixtures). The draft needs that job, and refuses to start
  without both digests (P47 covers a listed image without one).

5b decisions (owner, 2026-12-15, P67): images are built from `0.11.0-dev.2` on, and the
GHCR packages are public. Checked 2026-12-15: the `0.11.0-dev.2` index manifests of
`pirc-gateway`, `pirc-node` and `pirc-updater` are served to an anonymous pull (HTTP
200 without signing in); the packages took the public repository's visibility.

**5c Compose.** `deploy/docker/compose.yaml` and `.env.example`: `gateway`, `chat`
(per 5a) and `updater` in M10. Use a local test client and disposable credentials
for Compose acceptance; do not depend on the old Web app or on production pairing.
M11 adds the production `web` service (Flutter served by nginx), then verifies
v2 phone pairing and the complete install. The identity provider and TLS stay the
user's choice; the example binds to loopback. A new guide `docs/deploy/docker.md`
(Linux hosts only).

_Progress:_ built; the acceptance test passed on Ubuntu 24.04 x86_64 with rootful
Docker in `docker.yml` (2026-12-11, the daemon restart included) and on OrbStack
(arm64, not a supported host). Not measured: rootless Docker and Podman, arm64 on a
supported host. Files in `deploy/docker/`: `compose.yaml`, `gateway.env.example`,
`chat.env.example` and `pirc-images.env.example` (named so, not `.env.example`:
`--env-file pirc-images.env` replaces Compose's `.env`, so only the image
variables are interpolated and the settings are each service's `env_file`),
`init-secrets.sh`, `seccomp-chat.json` (generated by `seccomp.py`; CI checks
it is the generated one) and `apparmor-pirc-bwrap` (moved out of `spike/`). The
guide is [Docker Compose](../docs/deploy/docker.md). Measured and chosen:

- **The node link (owner accepted, 2026-12-11).** With
  `network_mode: service:gateway` the link works, but restarting or recreating the
  Gateway leaves the chat container with a dead loopback until it is recreated too,
  which breaks P46's one-service recreate. A service `net` (pinned Debian, `sleep`
  as `nobody`, never updated) now holds the network namespace that `gateway` and
  `chat` share: the link stays on loopback (`ws://127.0.0.1:8787`, no insecure
  override, no code change) and survives a Gateway restart and recreate without
  touching `chat`. Agents keep their own network namespace. Rejected: allowing plain
  `ws://` to a container peer (relaxes a rule) and TLS on the internal link.
- **Proxy address.** A host process connecting to the published port reaches the
  Gateway from the network's gateway address (rootful Docker, measured), so the
  network has a fixed subnet, `10.247.0.0/29`, and `PIRC_TRUSTED_PROXIES` is
  `10.247.0.1`. `127.0.0.1` is not trusted: the chat node shares that loopback (it
  gets `401` there). The proxy secret stays required. Rootless Docker and Podman
  forward ports differently and are not measured for this.
- **Secrets.** Compose mounted the files with the host's mode (on OrbStack its
  `uid`/`mode` settings showed no effect outside Swarm), so `init-secrets.sh` writes
  `0644` files in a `0700` directory, one token for both `node_token` and
  `node_tokens.json`; each service mounts only its own.
- **AppArmor.** `apparmor=pirc-bwrap` is ignored on a host without AppArmor
  (OrbStack); on an AppArmor host the profile is a host step in the guide.
- **No health check**: `/api/health` answers only the proxy; `depends_on` with the
  node reconnecting on its own. Open: a health check that needs no identity (an
  owner decision, as it changes the trust boundary).
- **Acceptance** `deploy/docker/compose-test.sh`: a copy of the install with
  disposable secrets, acting as the proxy through the published port: the chat node
  linked (`nodes: 1`), its sandbox ready, a request without the secret refused, and
  linked again after the updater's `up -d --no-deps --force-recreate gateway` and a
  restart, with the chat container unchanged; after a change to `net` and a plain
  `up -d` (Compose recreates `net`, `gateway` and `chat` together); and, in CI only,
  after a restart of the Docker daemon, as on a reboot. CI also checks that Docker
  refuses the chat container when `pirc-bwrap` is not loaded.
- **Shared namespace.** `gateway` and `chat` also share abstract Unix sockets
  (scoped to the network namespace): none at idle (OrbStack); not yet checked while
  the chat node's Chromium runs.
- **For 5d:** the files are relative to the project directory, so the updater
  container must see that directory at the same absolute path, and `net` is not
  part of a plan.

**5d Updater.** `pirc-updater`, a small separate image, is the only service that
mounts the Docker socket. **On rootful Docker, holding the socket is equivalent to
root on the host (P46)**: the updater is kept minimal, has no network listener,
accepts only the plan API on its Unix socket and checks every release against
GitHub itself. Rootless Docker is recommended wherever 5a shows the sandbox works
there. A socket proxy that filters the Docker API is not used in the first version:
the available ones filter by API section and cannot refuse, for example, a
privileged container. **Swapping digests (P46):** `compose.yaml` uses
`image: ${PIRC_GATEWAY_IMAGE}` (and one variable per service); the digests live in
`pirc-images.env`, writable only by the updater, with the previous file kept for
rollback. The updater image carries the Compose CLI and runs
`docker compose -p <project> --env-file pirc-images.env up -d --no-deps <service>`, so
it behaves as a manual update would; it does not reimplement Compose on the Docker
API. Its control socket is shared only with the Gateway.
The updater fetches the release from GitHub itself and runs the step 0 checks
(immutable release, asset digests, release file); it takes nothing from
the Gateway beyond the version of the approved plan. It pulls exact digests and can
recreate only the registered services in its own Compose project. On a Compose
host it is the update coordinator (6a). It accepts apply or rollback only for a
plan it prepared itself and with the consent token bound to that plan (step 6,
P37); a Gateway connection alone is not consent. Never accept arbitrary images,
commands or deployment definitions. The Gateway never holds the Docker
socket and agents never see either socket. The updater stays minimal, has its
own tests and is re-reviewed before release (M14).

_Progress (first part, run by the owner):_ `crates/pirc-updater` and the
`pirc-updater` image, run as `docker compose --env-file pirc-images.env run --rm
updater compose update <version>` (also `status`, `rollback`). Choices made here,
accepted by the owner on 2026-12-12:

- **No control socket or plan API yet.** Apply needs the consent token bound to a
  plan (P37, step 6 item 2), which does not exist; an API without it would accept a
  Gateway connection as consent. Running the updater by hand is the owner's consent.
  The long-running service, its socket shared with the Gateway, the plan, drain and
  backup come with 6a.
- **Shared GitHub reads.** The Gateway's fetcher moved to `crates/pirc-release-fetch`
  (the Gateway keeps its proxy rule through a client hook); the stand-in rule of
  `PIRC_UPDATES_GITHUB_BASE` moved to `pirc_release_info::github_stand_in`. The
  updater decides with `evaluate_offers` for the one version named: in the index and
  not withdrawn, immutable, consistent, newer; pre-releases need `--prereleases`; the
  waiting period needs `--now` and prints the hours since publishing.
- **The image file.** `pirc-images.env` gains `PIRC_UPDATER_IMAGE`, required (its
  service's image is interpolated on every Compose call). The updater rewrites only
  the Gateway and Node lines, never its own, and refuses any other line or an image
  not named `ghcr.io/mozufu/pirc-{gateway,node,updater}`. Files are replaced
  atomically with the old owner and mode; `pirc-images.env.previous` is the one to
  return to, and a failed update leaves it as it was.
- **Same path.** The service mounts the install at `${PWD}` and the updater sets
  `PWD` for its own Compose calls; it refuses to work unless a gateway container of
  exactly one project was started from that directory, and it recreates only
  `gateway` then `chat` of that project.
- **Health, for now:** each service must keep running its new image for 30 s
  without a restart, else the previous images come back. The Gateway's
  `/api/health` answers only the proxy; health from the Gateway comes with 6a.
- **Image:** Debian's `docker-cli` (26.1.5) and `docker-compose` (2.26.1), 285 MB;
  root in the container with `CHOWN` and `DAC_OVERRIDE` only (the socket is root
  anyway); `profiles: [updater]`, so `up` never starts it. Release CI builds, smoke-
  checks and pushes it with the others (three images in `images.json`).
- **Test stand-ins:** `PIRC_UPDATER_REGISTRY` (a loopback registry) is refused
  unless GitHub is a stand-in too. `compose-test.sh` serves releases made from the
  images under test through a local registry and static files: a withdrawn release
  is refused with nothing changed, an update with the chat node linked again, a
  release whose Gateway does not start returns by itself, and a rollback, with the
  image file's owner and mode kept. Passed on OrbStack and on Ubuntu 24.04 x86_64
  in `docker.yml` (2026-12-11).

- **Known limits.** The image pins Debian's Docker CLI and Compose, and the
  updater never updates itself (6a adds that): a host Docker that raises its
  minimum API version, or newer `compose.yaml` syntax, will need a new updater
  image put in by hand. The test pushes single-platform digests; pulling by a
  release's multi-architecture index digest is first exercised by the first image
  release. Not yet run: real GitHub over HTTPS from the image, arm64, rootless
  Docker (`DOCKER_SOCKET`), and the Release CI image jobs with the updater.
  Compose supplies `PWD` itself when the environment has none (sudo, cron), checked
  in the test.

5d is done (2026-12-15): step 6's update test runs on Compose (see the fifteenth part of
step 6).

**Done when:** the spike report is accepted; a fresh `docker compose up` gives a
working Gateway and the supported Node setup for the local test client; the update
test of step 6 passes on Compose. Production Web and phone pairing are M11 gates.

## Step 6 — Graceful update

Install kinds (P31):

| Kind                                    | Who replaces the software                                             | Previous version kept as                  |
| --------------------------------------- | --------------------------------------------------------------------- | ----------------------------------------- |
| Docker Compose (step 5)                 | the `pirc-updater` container                                          | the previous image digests                |
| Native archive under systemd or launchd | the native `pirc-updater` (6a) under systemd or launchd               | the previous binaries beside the new ones |
| Nix and NixOS                           | the user (pirc shows the advisory, the release link and the commands) | the previous generation                   |

**6a The updater and the coordinator.**

- **Deliverable.** A crate `crates/pirc-updater` with one binary, shipped in every
  native archive and as the `pirc-updater` image (5d). It holds no provider keys.
- **Two native modes (P46)**, chosen by `pirc-updater install`:
  - **System mode (recommended for an always-on Linux server).** A dedicated
    `pirc-updater` system account owns the install directory
    (`releases/<version>/` plus a `current` symlink the units start from). The pirc
    services run as a separate `pirc` account with read-only access to the
    binaries, so a Gateway or Node process cannot rewrite them. A polkit rule allows
    the `pirc-updater` account only `systemctl start|stop|restart|is-active` on the
    registered pirc units. Installing the units, the accounts and the rule is a
    one-time administrator step (root or sudo); the running updater is unprivileged.
  - **Same-user mode** (Linux user units and macOS LaunchAgents). The updater runs as
    the user who runs pirc. It gives the drain, backup and rollback of this step but
    **no privilege separation**: the pirc processes can rewrite their own binaries,
    as they can without an updater. The guide says so. macOS supports only this
    mode; a root helper for system services is not planned.
- **Native install.** `pirc-updater install --service gateway|node|chat --mode
system|user` writes the unit (or LaunchAgent) for itself, records the service name
  and the install paths it may replace in its own owner-only state directory, and
  checks that it can restart that service; it refuses an install path it cannot
  write rather than writing a root-owned path. `pirc-updater uninstall` removes the
  unit and the rule; `pirc-updater status` prints the registration and the mode.
  The guide is [Upgrades](../docs/deploy/upgrades.md), extended with these steps.
- **The coordinator** is the updater on the Gateway host (native or Compose), not
  the Gateway, because the Gateway is itself replaced. It owns the plan and the
  journal and drives every state: it asks the Gateway to drain, takes the backups,
  swaps, checks health, commits, resumes or rolls back. The Gateway only shows the
  plan, relays consent and obeys the drain fence.
- **Participants** are the updaters on node hosts (P48). A participant talks to its
  local node process over a local owner-only socket, and the node relays its
  messages over the existing authenticated node link to the Gateway, which hands
  them to the coordinator; no new HTTP route or node-token use is added. The relay
  uses an updater envelope that is versioned separately from
  `NODE_PROTOCOL_VERSION` and accepted by every node link: when the two sides'
  node protocols differ during an update, the link opens in an update-only mode
  that carries nothing but that envelope, so an update never depends on the node
  protocol of the version being replaced. The envelope ships in 0.11.0 and later
  releases keep its older side compatible. A node without the updater is
  manual-only and blocks a protocol/schema-changing update (P38). Each participant
  checks the plan against GitHub itself. While the Gateway restarts, participants
  keep their state durably and continue when the link returns. Order within a plan:
  drain, back up every host, swap remote nodes, swap the Gateway host, health of
  all, commit.
- **Updating the updater** is never part of a plan. After a plan reaches `done`, a
  newer updater is installed as its own small step: natively, the service manager
  starts the new binary and a shipped fallback unit (systemd `OnFailure=`, a
  launchd wrapper) restores the previous binary if it is not healthy within
  60 seconds; on Compose, a one-shot helper container from the new image recreates
  the `updater` service and restores the previous digest on the same failure. Each
  updater can read the journal format of the previous release.

_Progress (first part: the plan and the journal):_ built for the Compose updater
of 5d.

- **The plan** is `crates/pirc-update-plan`, shared by the updater and the Gateway:
  the fixed fields the owner approves (ID `upd_<32 hex>`, action, consent kind,
  install, from and to versions, the checked release, the changed components and
  their artifact digests, creation time), with states, snapshots and receipts
  recorded beside it, never in it. **Digest (accepted by the owner on
  2026-12-13):** SHA-256 of the plan's JSON with keys sorted, the Gateway's
  `payload_hash` rule, so a bound grant (6b) and the updater compute the same
  value; one test vector is checked in both crates.
- **States** are step 6's list plus `aborted`, `expired`, `rolling_back`,
  `rolled_back` and `recovery_required`, as a transition table with tests. A plan
  the owner ran by hand (`owner_cli`) may go from `ready` to `swapping` and from
  `committed` to `done`; a plan approved by a bound grant may not, so the socket
  API cannot skip consent, drain or backup.
- **The journal** is one append-only file per plan, flushed before each step, in the
  updater's state directory (`PIRC_UPDATER_STATE_DIR`, by default
  `/var/lib/pirc/updater`; on Compose the volume `updater`, mounted only by the
  updater). It holds the plan, its digest (checked on reading) and the
  previous-images file to put back. A torn last line is ignored; damage, two
  unfinished plans or a newer format stop the updater.
- **Reconciling:** a run that finds an unfinished plan finishes it and does
  nothing else: aborted before any swap, done after the commit, rolled back in
  between (`recovery_required` if that fails, retried by the next run).
  `compose-test.sh` kills the updater while the new Gateway settles and checks
  that the next run rolls back the same plan.
- **Consent (accepted by the owner on 2026-12-13):** the
  Gateway spends the bound grant (`redeem_bound`) and passes the plan's ID and
  digest with the owner's choice (**Update now**, or **Update when idle** and its
  deadline) over the updater's socket. The updater accepts that once, only for a
  `ready` plan it prepared itself with the same digest, and records it in the
  journal. No separate secret travels: the socket is a file in a volume shared
  only by the Gateway and the updater (never the chat node, which shares the
  Gateway's network namespace), and P37 does not defend against a compromised
  Gateway.

_Progress (second part: the control socket and the plan API, 2026-12-13):_ built
for Compose. Choices made here, for the owner to accept:

- **Service.** The `updater` service runs
  `pirc-updater compose serve --socket-owner 10001:10001` (`init`,
  `restart: unless-stopped`, no profile); `run --rm updater compose update` (and
  `rollback`, `status`) works as before. The socket is
  `/run/pirc-updater/updater.sock` in the volume `updater-socket`, mounted by the
  updater and, read-only, by the Gateway (`PIRC_UPDATER_SOCKET`); never by `chat`.
  A path socket, not an abstract one (scoped to the network namespace `chat`
  shares). Mode `0600`, owned by the Gateway's user; a stale socket is replaced, any
  other file is refused. No `SO_PEERCRED` check. The chat node runs as the same
  user (10001), so the volume, which `chat` does not mount, is the boundary; the
  mode keeps out every other user.
- **Protocol** (`pirc_update_plan::socket`, protocol 1): one JSON line each way,
  at most 256 KiB, 5 s to send. Requests `status`,
  `prepare { version, prereleases }`,
  `consent { plan, digest, choice, deadline?, overrun }` and `cancel { plan }`,
  read strictly (unknown fields refused); answers read leniently, as either side
  may be a release ahead. Another protocol is refused with the updater's. There is
  no apply or rollback request.
- **Prepare** checks the release as a run by hand does (the waiting period does not
  stop it), records the plan with `consent: bound_grant` and the end of the
  waiting period, answers in `preparing` and pulls the images on a worker that holds
  the install lock, each pull stopped after 30 minutes; the plan becomes `ready` or
  `aborted`. Each connection is answered on its own thread, so `status` answers
  while a prepare reads GitHub. Pre-releases follow the
  Gateway's setting (P52), never the client.
- **Consent** is accepted once, for the active `ready` plan of that ID and digest
  prepared for a bound grant, and recorded in the journal with the choice, its
  deadline, the overrun policy and the time; **Update when idle** is refused inside
  the waiting period (P54). Lifetimes: a `ready` plan expires 20 minutes after it
  became ready (request plus grant); **Update now** 15 minutes after consent (P44);
  **Update when idle** 24 hours unless the owner chooses, at most 7 days; an extra
  drain wait of 1 to 120 minutes. A timer ends a plan past its deadline as `expired`,
  and aborts a `preparing` plan no worker pulls for; it takes the install lock only
  then, so a run by hand is never kept out.
- **Cancel** aborts a plan prepared for a bound grant in `ready`, `consented` or
  `waiting_idle`; a plan run by hand is never touched over the socket.
- **Interplay.** A run by hand aborts a plan prepared through the Gateway that has
  not started (as it reconciles any unfinished plan). At start the service
  reconciles a plan left while changing the install, aborts one left while
  preparing, and keeps one waiting for the owner until its deadline.
- **Gateway** (`crates/pirc-gateway/src/updates/plan.rs`):
  `GET|POST /api/updates/plan` and `POST /api/updates/plan/{approval,consent,cancel}`.
  It parses each plan with `Plan::from_value`, computes the digest itself (refused
  if it differs from the updater's) and writes the bound summary from that plan.
  Approval and consent need a paired device and a plan prepared for a bound grant.
  Consent checks the plan is still `ready` with that digest and that the updater
  would take the choice, spends the grant, then sends the consent (again for up to
  5 s while the updater is busy): if the updater refuses after that, the grant is
  gone and the owner approves again (fail closed). `GET /api/capabilities` lists
  `updatePlan`. The bound grant approves the plan only; the choice, deadline and
  overrun policy come from the device afterwards, as P63 decided, so the extra
  confirmation of an early **Update now** (P54) is the client's.
- **Checked:** unit tests of the protocol, the journal records, consent, expiry,
  cancel and the socket (updater), and of the routes against a stand-in updater
  (Gateway); `compose-test.sh` checks the socket's owner and mode, that `chat` does
  not see it, and a plan prepared through the Gateway and cancelled.

_Progress (third part: the drain fence, 2026-12-13):_ built for Compose. The owner
decided: a message sent during the drain is refused with a retryable `409`, the
Gateway polls the updater, and a run waiting for the owner's input has ended its
reply. Choices made here, for the owner to accept:

- **Starting.** **Update now** starts draining right after consent; **Update when
  idle** records `consented`, then `waiting_idle`, until the Gateway reports
  `idle` (socket request `idle { plan }`). Before draining, the updater reads the
  release on GitHub again on a worker that holds the install lock: a refused
  release (withdrawn, for one) or a plan that comes out different (other than its
  ID and creation time) aborts the plan, a deadline passed meanwhile expires it,
  and otherwise it records `draining` with `since`, `limit` (10 minutes later) and
  `until` in the journal. An **Update now** plan no worker started (after a restart,
  or while a run by hand held the lock) is started by the timer.
- **The fence** is one row in the Gateway's database (`update_drain_fence`,
  schema 1136), so a Gateway started during an update starts fenced. The Gateway
  polls `status` every 2 seconds while a plan waits to drain, drains or holds the
  fence (else every 15), puts the fence up for a plan approved through a bound
  grant from `draining` to before `resuming`, and lifts it when the updater
  answers with that plan ended or out of those states; never while the updater
  cannot be reached. While it is up: session commands but Stop and the first
  message's dispatch and retry answer `409 update_draining`; pot wakes stay
  queued; due schedules keep their fire time and a run by hand is refused (`409`);
  pot work cannot open or be instructed (the pot gets the `409`), and an approval's
  answer is not told to its work session (as when that delivery fails). Lifting it
  kicks the pots and runs schedules due while it was up as if on time (their grace
  grows by the time the fence was up).
- **Drained** (`drained { plan }`) is sent after two polls in a row, with the fence
  up, that find nothing in progress: no node reports a run `queued`, `running` or
  `stopping`, and nothing was handed to a node in the last minute without an
  outcome (a command `dispatched`, a pot wake `delivering` or `delivered`, a
  schedule run started). `idle` uses the same test without the fence. Runs are known
  from what the nodes report, in memory, so nothing is reported for 30 seconds
  after the Gateway starts, nor for 5 minutes after a node's link dropped while it
  had a run. Each report is sent again after 30 seconds if the plan did not move.
  Answers to a waiting question are not fenced: an answer restarts the run and the
  drain waits for it. A plan the Gateway cannot parse leaves the fence as it is;
  without an updater configured, a fence left over is lifted at start.
- **Overrun.** At `until` the timer aborts the plan: at the limit for **cancel**,
  after the extra minutes for **wait**. **Stop at the next tool boundary** asks the
  runs to stop there and aborts 5 minutes after the limit (seventh part, below).
  The owner can cancel a `draining` plan.
- A drained plan is backed up and applied (fourth part, below);
  `compose-test.sh` checks that a consented plan fences the Gateway, is drained
  and lifts the fence.

_Progress (fourth part: backup and apply, 2026-12-13):_ built for Compose. The owner
decided: after the drain the updater backs up, swaps the images, checks that every
service stays up, commits and lifts the fence, and before the commit puts back the
old images and the state; the updater's service mounts the Gateway's and the chat
node's volumes; a run by hand backs up and restores too. Choices made here, for the
owner to accept:

- **States.** `drained` records `backing_up` and hands the install lock to a worker
  in the same step, so nothing else can take the plan between them. The worker takes
  the snapshot, records `swapping` with `"snapshot": true`, swaps, restarts, then
  `all_healthy`, `committed`, `resuming` and `done`. A run by hand goes `ready` →
  `backing_up` (new for `owner_cli`) the same way. A failed backup aborts the plan
  with nothing changed; a crash while backing up aborts it at start; a plan left
  after its commit is finished at start, and one a stopped worker left while
  swapping is rolled back by the timer.
- **Snapshot.** Step 4's `snapshot` bundles of the Gateway (its database and state
  files) and the chat node (database and workspace memory; transcripts and uploads
  only when the release rewrites them, P51), written in
  `<updater state>/snapshots/<plan ID>` with `hosts.json` (where the state was
  taken from and its owners) and read back before swapping. The last three are kept,
  plus the open plan's. A rollback restores from `hosts.json`, with both services
  stopped, and never asks the containers the failed update left.
- **Trust.** The services own their volumes and the updater is root, so each state
  path must be a name directly in its volume, a link there is refused when backing
  up and when restoring, the volumes must be mount points (an old `compose.yaml` is
  named), databases and tree roots are read without following a link, and a restore
  writes files exclusively and sets owners with `lchown`.
- **Way out.** `--no-backup` (update and rollback by hand) neither backs up nor
  restores state; a plan that was backed up but lost its snapshot stops a rollback
  until that run.
- `compose-test.sh` checks an update through the Gateway (drained behind the fence,
  backed up, updated, fence lifted, snapshot kept) and one whose new Gateway does
  not start (images and state put back, fence lifted), and the same failure by hand.

_Progress (fifth part: the App's update sheet, 2026-12-13):_ built. Choices made
here, for the owner to accept:

- **Client.** `UpdatePlanApi` in `pirc_client` reads `GET /api/updates/plan` and
  sends prepare, approval, consent, cancel and renew; times are read and written
  as the updater writes them (UTC, whole seconds).
- **About and updates** gains **Install an update** when the Gateway lists
  `updatePlan`: **Prepare the update to …** for the newest offer, the active plan's
  state (read on `updates_changed` and every 3 seconds while it moves), **Review
  and approve** for a `ready` plan prepared for a bound grant, **Cancel the
  update** from `ready` until backing up (the updater does not cancel a plan it is
  preparing), and the last plan's outcome. A plan run by hand is
  shown, never approved or cancelled from the app.
- **The sheet** shows the Gateway's summary as plain text (hidden characters as
  escapes) and the first 16 characters of the digest, the release's summary and
  the titles of the advisories it fixes (from `GET /api/updates`), the hosts it
  updates (on Compose the Gateway and the chat node) and the nodes it does not
  update by name, an **estimated** downtime of 1 to 2 minutes after the drain (not
  measured: the owner may change or remove it), the waiting period (hours
  since publishing; only **Update now**, confirmed once more), what stops,
  **Update when idle** with 6, 24 (default), 72 or 168 hours, and the overrun:
  **Cancel the update** (default), **Wait longer** (15, 30, 60 or 120 minutes) or
  **Stop them at the next tool step**. **Approve in a browser** opens the bound
  request; the app refuses (and cancels) a request whose binding names another
  digest than the plan it showed, claims the grant with the digest and spends it
  at once on the consent. A claim or consent that fails is not tried again (the
  grant may be spent); the owner approves again. **Not now** cancels the plan.
- **The drain.** The Chat and Work tabs show a banner while `draining` is true. A
  message refused with `update_draining` keeps its draft with a note (a first
  message stays **Not sent** with the same note); **the app
  does not resend it by itself**, as drafts are never sent automatically (N8). The
  plan's wording "resends a refused message afterwards" is read as: the owner
  sends it again.
- **The Web app** approves in the browser itself (the eleventh part below).
- Checked: client unit tests; App widget tests (prepare, both choices with the
  exact consent bodies, the second confirmation, a request bound to another
  digest, **Not now**, a plan run by hand, Web, the banner, the composer).

_Progress (sixth part: renewing consent, 2026-12-13):_ built (P37: "re-approval of
the same plan renews it without re-downloading"). Choices made here, for the owner
to accept:

- **What is renewed.** The last plan, when it is `expired` (only a plan that never
  started draining expires), was prepared for a bound grant, no plan is active,
  and it expired at most 24 hours ago. A cancelled or aborted plan is prepared
  again.
- **How.** Socket request `renew { plan, digest }` (protocol 1; an older updater
  refuses the unknown request as invalid). The updater reads the release on GitHub
  again (the plan must come out the same but for its ID and time) and checks that
  each image the plan changes to is still on the host with the plan's version
  label; nothing is pulled. It then records `ready` again with `"renewed": true`,
  which clears the earlier consent and drain, so the plan expires 20 minutes later
  like a new one. The state table allows `expired → ready` only for a bound grant.
- **Consent.** Renewing needs no grant (like preparing, it changes nothing); the
  renewed plan keeps its ID and digest and is approved with a new bound grant and
  consented as before. Gateway route `POST /api/updates/plan/renew`; App action
  **Approve the update to … again**.

_Progress (seventh part: stopping at the next tool boundary, 2026-12-13):_ built.

- **Agent.** The RPC command `abort_at_tool_boundary` lets the running tool call
  finish, then aborts the run: the calls after it in the same reply are recorded as
  not run and no further model request is made. With no call running (a model
  request, a wait) the run is aborted at once; with no run nothing happens. How an
  abort is written to the transcript is unchanged.
- **Node.** `POST /api/sessions/:id/stop-at-tool-boundary` checks ownership like
  every session route and sends the command to a live runner, past an execution
  fence as `abort` is. Host commands are left alone: the drain waits for them as
  for any run.
- **Gateway.** While the plan approved through a bound grant is `draining` past its
  `limit` with the overrun `tool_boundary`, the drain watch asks the node of each
  session with a run in progress, in the session owner's name, and asks again every
  30 seconds. A node without the route answers `404`, which is ignored.
- **Updater.** For `tool_boundary`, `until` is the limit plus
  `TOOL_BOUNDARY_GRACE_SECONDS` (5 minutes); then the plan is aborted as before.
- **Queued messages.** The agent's queue is only in memory. A stop does not clear
  it (unlike **Stop**, which hands the cleared text back to the client), so a
  message queued before the stop starts the next run, which the Gateway asks to
  stop again; a session that keeps running past the grace cancels the update. No
  message is lost, at the cost of an update that may not happen.
- **For the owner to accept:** the 5-minute grace, and keeping queued messages
  (the other choice, holding them, would lose them when the runner restarts).

_Progress (eighth part: native modes, 2026-12-13):_ built and tested with stand-in
service managers; not yet run against a real systemd or launchd.

- **Archive.** Every native archive holds `bin/pirc-updater`. The updater downloads
  the archive for its platform, checked against the release file's size and
  SHA-256 (`pirc-release-fetch`), and unpacks only directories and regular files
  under its one top directory into `releases/<version>/`.
- **Plan.** `Install::Native { mode, root, platform, services }`; the plan's change
  is the archive (`v<from>` to `sha256:<hex>`). The journal, its states, the
  snapshots and the socket protocol are the Compose updater's.
- **Apply.** Back up, move `current` (a new link renamed over it), restart the
  Gateway, then the chat node, then nodes, each checked to keep one process for the
  settle time; on failure `current` goes back and the state is restored. A plan
  left under way is reconciled at start as on Compose.
- **Install.** `pirc-updater install` registers one service at a time (role, unit or
  label, state directory), checks that it starts from `<root>/current/bin/` and
  that its manager knows it, and writes the updater's own unit or LaunchAgent; in
  system mode also a polkit rule for `start`, `stop` and `restart` of exactly the
  registered units. It never starts or enables anything.
- **System mode, the owner's choices.** The updater runs as `pirc-updater` with the
  `pirc` group and requires `User=pirc` in each service unit. It does not read the
  services' state, which they keep private (P68): `install` writes a one-shot unit,
  `pirc-updater-state.service` (`User=pirc`, `StateDirectory=pirc-snapshots` mode
  `0700`, no network, no capabilities, read-write only on the two state directories),
  that runs step 4's `snapshot` and its restore, discard and prune; the updater
  restarts it (the polkit rule allows `restart` of exactly that unit besides the
  registered services). The control socket is `0660`, so only the `pirc` group (the
  Gateway, and nodes on the same host) can connect. (Until 2026-12-15 `install` gave
  the state to the `pirc` group and required `UMask=0007`; that could not work, since
  the services create directories `0700` and files `0600`.)
- **Not covered:** a native Gateway host must register the chat node, because both
  are backed up; Nix installs stay manual (P31).

_Progress (ninth part: updating the updater, 2026-12-13):_ built and tested with
stand-ins for Docker, the service managers and the socket.

- **Compose.** The release's `pirc-updater` image is recorded when a plan is
  prepared (`updater-next`). After the plan is `done`, the updater pulls it and
  starts a one-off container of the `updater` service from it (`docker compose run`,
  detached, named `pirc-updater-swap`) that runs `compose update-updater`. The helper
  takes the install lock, refuses while a plan is under way or for an image other
  than the recorded one, rewrites only `PIRC_UPDATER_IMAGE`, recreates `updater` and
  waits 60 seconds for `status` on the socket; otherwise it writes the previous image
  back.
- **Native.** The updater starts from `<root>/updater`, which only this step moves
  and pruning keeps. Same-user mode starts the job with `systemd-run --user` or, on
  launchd, as a process in its own group (the LaunchAgent sets
  `AbandonProcessGroup`). The job runs the new binary, which first reads the
  registration and the journal.
- **System mode, the owner's choice:** the polkit rule stays limited to the pirc
  services. The updater moves its link itself, under the install lock, after checking
  that the new binary runs, and the administrator only restarts the service (changed
  2026-12-30). No documented step runs a binary under the install root as root; the
  release it left is kept, and the same command run as `pirc-updater` puts it back.
- **Not built, the owner's choice (2026-12-14):** a systemd `OnFailure=` fallback
  unit. The 60-second check runs in the job, which outlives the updater it replaces;
  a new updater that crashes later is restarted by `Restart=on-failure` (systemd) or
  `KeepAlive` (launchd), and the previous one is put back by hand.
- **Journal formats:** journals written by 0.11.0 are kept as test fixtures
  (`crates/pirc-updater/src/journal_fixtures`), so a later updater that cannot read
  them fails CI.
- **A try is made once** per updater image or version (`updater-attempt`).

_Progress (tenth part: nodes left behind, 2026-12-13):_ built, the first part of
participants, as the owner chose ("block-only first").

- **Gateway.** Preparing, and consent before the grant is spent, refuse with
  `422 update_refused` an update whose release changes the node protocol or the node
  schema while a node in `PIRC_NODE_TOKENS` other than the chat node (which the
  coordinator updates) is registered, and name those nodes. An offline node is taken
  to run the schema the connected nodes report; a release the Gateway has not
  checked counts as changing nodes. Other releases update the Gateway host alone.
- **The owner's choice for participants:** the update-only node link is accepted
  (a link whose node protocol differs from the Gateway's is kept open for the
  updater envelope alone, with the node's token as today). Built in the sixteenth part.

_Progress (eleventh part: the forward-auth confirmation, 2026-12-13):_ built (P37:
"Web-only owners use the equivalent forward-auth confirmation").
`POST /api/updates/plan/browser-consent` takes the owner's choice from a forward-auth
identity only, never a device, with the allowed-Origin checks of every browser
change, and only while the owner has no paired device (the owner's choice: a paired
owner approves on the device, with its bound grant); it names the ready plan's digest and repeats its target version, and is
checked as device consent is but for the grant. The Web app's sheet asks for the
waiting-period confirmation when there is one, then for the version, and sends it.
The Web build is served from M11; nothing here depends on that.

_Progress (twelfth part: the done-when checks that run here, 2026-12-13):_
`deploy/docker/compose-test.sh` passed, all 30 checks, with images built from this
tree, on OrbStack (Linux arm64 under macOS, rootful); this is not the Linux CI the
done-when names. It now also covers the updater updating itself and falling back:
the release lists an updater whose `serve` never answers, which is put back, then
one that works, which stays. The run found that the image's Compose (Debian's
2.26) has no `run --pull`; fixed. What the Compose test and the unit tests cover
of the done-when list:

- covered: a mismatched plan digest; a withdrawal before draining and during it; a
  plan that expires waiting for the owner, and an **Update when idle** deadline;
  the updater updating itself and falling back (Compose run here; native with
  stand-in service managers); a killed updater after drain (the same plan waits,
  and goes on when the Gateway, which reports `drained` again while the plan
  drains, tells the new updater; past the drain's time it ends, nothing changed),
  while backing up (aborted, the partial snapshot removed, nothing switched), while
  restarting (after the swap, before commit; the services migrate their own
  databases as they start, so this is also a kill during a migration) and after
  commit, each under the same plan ID; post-commit recovery keeping what was
  written since (the snapshot is never restored); pre-commit
  rollback restoring the state; the fence holding wakes, schedules and new runs,
  and a run in progress holding the drain; a reply in progress, a queued pot wake
  and a schedule due during an update, each done exactly once after the Gateway and
  the chat node restart, or are killed as a host that dies after the drain kills
  them; until the plan commits, the restarted processes do no work (the fence is
  up again, the wake and the schedule wait, a prompt is refused)
  (`crates/pirc-conformance/tests/update_drain.rs`, with a stand-in coordinator on
  the control socket; it restarts the same build, run on macOS); an offline node with a protocol change
  (blocks before drain); journals of 0.11.0 still read.
- not covered: that same check between two different builds for the Compose
  install on Linux CI; an
  offline node updated on reconnect, refused after 7
  days, and the update-only link (not built); an unsupported node, beyond what
  block-only gives (a node with no participant is one more registered node: it
  blocks a protocol- or schema-changing update, and no test registers one as
  such); a participant lost after swapping;
  a token expiring before draining (the grant's expiry is tested in the grant
  store, but no test sends an expired grant to `/consent`); a failing migration in
  a real update beyond a Gateway that does not start; a killed host with the real
  updater on it (the updater's own restart is tested apart); processes of two
  different versions refusing work together, beyond the fence.

_Progress (thirteenth part: the native update on real service managers, 2026-12-14):_
`.github/workflows/native-update.yml` builds this tree twice as product versions
1.0.0 and 1.0.1 (`scripts/native-update/build.sh` rewrites the workspace version,
builds the Gateway, the chat node and the updater as an archive, and puts the
archives behind a loopback stand-in for GitHub), installs the first with
`pirc-updater install`, and runs `crates/pirc-conformance/tests/native_update.rs`
against it with the real updater, the real service manager and the `update_drain`
scenario and fake model. What it shows, once per job:

- covered, on Linux CI with real systemd in same-user mode (`scripts/native-update/linux.sh`,
  user units, Actions run 49341332171) and on macOS with real launchd (LaunchAgents in the
  runner's GUI domain, `scripts/native-update/macos.sh`, run 49324123740): 1.0.0 updated to
  1.0.1 with a reply in progress, a queued pot wake and a schedule due during the update, each
  completed exactly once, with the fence up until the plan commits; the updater then running
  1.0.1 itself; a release whose Gateway does not start rolled back with the state from before
  intact; a killed updater (SIGKILL) followed by the next updater rolling the same plan ID
  back and keeping the data; a kill after the commit followed by the next updater finishing
  the same plan ID and keeping what was written since (the kill is a write fault on
  `native-previous` followed by SIGKILL, so the plan stays committed).
- found and fixed by this: launchd reports a starting job as `xpcproxy`, which the settle
  check read as not running; and a service put back by a rollback was bootstrapped but not
  started, so a launchd rollback failed. Both are in `native/service.rs`.
- system mode on real systemd was not covered by this part: its leg reached the backup and
  stopped there, because the updater read the services' state through the pirc group and
  the services create it `0700` and `0600` (see the fourteenth part). Not covered: the bound-grant approval
  (consent is sent on the control socket, as `compose-test.sh` does); the update-only link and
  participants; archives without the Web bundle, built with a lighter release profile than the
  published one; a killed host rather than a killed updater.

_Progress (fourteenth part: the native update in system mode, 2026-12-15):_ the owner chose
that the state's owner backs up and restores it (P68). `pirc-updater install` writes
`pirc-updater-state.service`, a one-shot unit that runs `pirc-updater native state-job` as
`pirc`; the updater writes a request file in its runtime directory, restarts the unit through
the polkit rule (`restart` of exactly that unit) and, when it fails, reads the reason from a
result file the job leaves; the snapshot is in `/var/lib/pirc-snapshots` (`0700`, owned by
`pirc`), which the updater cannot read. The same job discards a snapshot of an updater killed
while backing up and prunes after a plan ends. The services' modes are unchanged.

- covered, on Linux CI with real systemd in system mode (the `pirc` and `pirc-updater` accounts,
  the polkit rule, the control socket for the `pirc` group; `scripts/native-update/linux.sh`,
  Actions run 49522041731): the scenario of the thirteenth part, including the rollback with the
  state from before intact, the killed updater recovering the same plan ID and the kill after the
  commit. The leg no longer needs `continue-on-error`.
- tested with stand-ins (`cargo test -p pirc-updater`): the unit and rule rendering, the request
  and result files, the backup, the rollback restore, a failed backup naming its reason, and the
  recovery of a plan left while backing up or restarting.
- not covered: more than one `pirc` process writing to the state during the backup beyond what
  SQLite's online backup handles (as in the other modes).

_Progress (fifteenth part: the Compose update between two builds, 2026-12-15):_
`deploy/docker/compose-test.sh` with `crates/pirc-conformance/tests/compose_update.rs` updates
a Compose install between two real builds (`deploy/docker/next-build.py` makes the second:
another version, node protocol and Gateway schema step) with the real updater, on Linux CI with
the host's Docker daemon restarted as a reboot would (Actions run 49562321855, all checks
passed):

- covered: the update through the Gateway (bound grant, drain behind the fence, backup, swap,
  commit) with a reply in progress, a queued wake and a schedule due, each run once and none
  before the commit; a write after the commit surviving a killed host; a failing migration
  (the new Gateway stops on its step, the plan rolls back, the state from before is restored,
  the work runs once); the host killed after the swap and the new Gateway's migration (the
  same plan ID rolled back when Docker returns); the new Gateway refusing the old chat node
  until it is swapped, and a node of either build refused by the other build's Gateway; a
  grant that expired before draining refused with nothing changed; the cases of the earlier
  parts (killed updater, failed start, the updater updating itself and falling back,
  withdrawal, cancel).
- tested with stand-ins, not on Compose: **Update when idle** and its deadline
  (`serve/tests.rs`, `drain/tests.rs`), a mismatched plan digest (`plan/tests.rs`), a
  withdrawal or a late start after draining began (`serve/tests.rs`).
- the test script starts by hand, and reports, a container that Docker did not bring back
  within 30 s of a simulated host kill (seen once, for the updater, after SIGKILL followed at
  once by a daemon restart); the scenarios test the updater's recovery, not Docker's restart
  policy.

_Progress (sixteenth part: the updater envelope and the update-only link, 2026-12-16, P66 part 1):_
built on branch `p66-envelope` (`8cefa12f` the types, the link and the relay, `5b631a7c` the conformance tests); checks in Actions run 49734674519 (see the next paragraph for its one failure). What P69 fixed
is built as follows (the contract is section 19 of
[behavioral contracts](../docs/architecture/contracts.md#19-the-updater-envelope-and-the-update-only-node-link)):

- **The register field and the frames** (`pirc_protocol::updater`, `fixtures/updater-envelope/`).
  `register` carries `updater: { envelope: [1] }`, read by the Gateway from the raw frame
  before it compares node protocols (`LinkSession::register`). The envelope is
  `{ type: "updater", envelope, id, plan, body }`; `body` is any JSON value and is never read
  by the node or the Gateway. Every release before 1.0 accepts version 1
  (`ACCEPTED_ENVELOPE_VERSIONS`). `NODE_PROTOCOL_VERSION` did not change: the register field is
  optional and the new frames (`updater`, `updater_refused`, `update_only`) are additions the
  update-only mode itself exists to carry. The fixtures are the frames a 0.11.0 build sends; a
  test in `pirc-protocol` parses and re-serializes them, and `register-later-protocol.json`
  shows the field read from a frame of a protocol this build cannot parse.
- **Size limit: 64 KiB for a whole frame**, checked by the participant socket, the node, the
  Gateway (both directions) and the coordinator's reply. It matches the other small node-link
  requests (an agent request is 64 KiB), holds a plan step, a digest, a result and a log
  excerpt, and stays far below the control socket's 256 KiB line.
- **Update-only link** (`nodes.rs`): protocols differ and a version is shared: the Gateway sends
  `update_only` instead of `registered`, keeps the link in its own table (never in the registry
  that work is dispatched through) and reads `updater` frames and heartbeats only; anything else
  is ignored and logged once per link. The node sees `update_only`, registers nothing, starts no
  agent gateway, mirror or activity, and says so in its log. No common version: closed with
  `4426` as before, and the Gateway remembers the node so that `GET /api/updates` lists it with
  `link: "refused"` and `manualUpdate: true`. A node on the Gateway's protocol that announced no
  envelope (before 0.11.0) is `manualUpdate: true` too. A registration on the Gateway's protocol
  replaces an update-only link, and the reverse.
- **Relay.** Node side (`participant.rs`): a Unix socket, `PIRC_PARTICIPANT_SOCKET`, default
  `<state>/participant.sock`, mode `0600` (set right after bind, like the updater's own socket),
  peers other than the node's user or root refused, one participant at a time (a new connection
  replaces the old). Gateway side (`updates/relay.rs`): one `relay` request over the existing
  control socket per participant message; the coordinator's answer may carry one envelope for
  that node, which goes back on the same link. The coordinator never opens a connection, so a
  participant that waits for something asks with a message of its own. **Buffering:** none
  beyond one message of a node in flight to the coordinator and eight nodes at once on the
  Gateway; on the node, the link may hold four envelopes' worth before a message is refused
  as `busy` and four messages wait for the participant, the rest dropped. The participant asks
  and waits, so a bigger buffer would only hide a stuck peer; refusals are named
  (`updater_refused`: `invalid`, `too_large`, `version`, `unavailable`, `busy`, `unsupported`).
  Delivery is at most once, by message `id`.
- **The updater** answers `relay` as `unsupported` for now (`serve.rs`): the coordinator's
  side of the participants is part 2.
- **Tests.** Unit: `pirc-protocol` (types, fixtures), `nodes/update_only_tests.rs` (the
  update-only mode, the page, replacement), `updates/relay/tests.rs` (the relay with a
  stand-in coordinator), `participant/tests.rs` and `link.rs` (the socket and the node's mode),
  `serve/tests.rs`, `pirc-config`. Conformance (`update_only_link.rs`, `update_only_node.rs`):
  the real Gateway and node binaries, a node and a Gateway played by the test, a stand-in
  coordinator; no snapshots.
- **CI.** Actions run 49734674519 (`check.yml` dispatched on the branch): every job passed
  except the conformance step of "Release executables", which failed on one snapshot:
  `node_side_link` (`crates/pirc-conformance/tests/snapshots/node_side__node_side_link.snap`),
  whose recorded `register` frame now also holds `updater: { envelope: [1] }`, the field P69
  asks for. The snapshot is not accepted here: it is the owner's to record from the Linux run.
  The two new conformance test files and every other conformance test passed in that run.
- **Still the block-only rule.** A registered node still blocks a protocol- or schema-changing
  update (`nodes_left.rs`), also one with an update-only link: no participant steps exist yet.

**Still to do for P66 (part 2):** the coordinator's side of `relay` and the participant in
`pirc-updater` (hello, a participant that is a real updater of the node host), the plan across
hosts (preflight, backup, swap and health on node hosts, in the order of the participants
bullet), offline nodes updated on reconnect and refused after 14 days, a participant lost after
swapping, replacing the block-only rule by the participants' presence, and the Flutter app's
page for `manualUpdate` nodes (the release link).

_Progress (seventeenth part: participants on node hosts, 2026-12-16, P66 part 2, design):_
the protocol is [contracts section 20](../docs/architecture/contracts.md#20-the-update-participant-protocol).
Choices made here, for the owner to accept:

- **Level-triggered.** The coordinator keeps no queue and sends no command: it answers each
  participant message with the step the plan's journal says that participant is at. Lost,
  repeated or late messages change nothing, and a coordinator that restarts rolls the plan
  back as it does on one host, which every member learns from its next report.
- **Members.** The participants present when the Gateway has drained and that prepared (a
  node host runs `pirc-updater native participate`, registered with `install --service
node --state <dir>`, same-user mode). A present participant that fails preflight or
  does not prepare in 5 minutes aborts the plan before it drains; one that fails after
  backing up rolls it back before the commit. An absent node is left out and caught up.
- **Catch-up and the 14 days.** A returning node whose release is older than the last
  finished update is told to update itself for 14 days after that plan was committed on
  the Gateway host (the time of the journal's `committed` record; owner decision of
  2026-12-17, it was 7 days from the owner's consent); after that it is `lapsed`, and the
  owner's next approved update takes it along if its release is not newer than that
  plan's `fromVersion`. The step's `until` is the commit time plus 14 days and
  `approvedAt` stays the owner's consent time (the plan's start for a plan run by hand),
  shown for information only; no wire field changed. No new approval screen is built for
  it: the node is shown as needing a manual update with the release link until then.
- **Presence at the Gateway.** The Gateway counts a node as having a participant when a
  relayed message of it was answered by the coordinator in the last 90 seconds; that
  replaces `nodes_left` (a node without a present participant still blocks a protocol- or
  schema-changing update, an offline node too, as P38 says). `manualUpdate` is true for a
  node without one.
- **Not built yet / limits.** System mode (the node's participant socket accepts only the
  node's own user, and the state job knows only the Gateway and the chat node) stays
  manual; a Compose coordinator takes part in the same exchange.

_Progress (eighteenth part: participants on node hosts, 2026-12-16, P66 part 2, built):_
the participant protocol, both sides, and the plan across hosts are built and tested.

- **Built.** `pirc-update-plan::participant` (the messages), `pirc-updater/src/cross.rs` (the
  coordinator's `Roster`: presence, members, the order, the limits; `Cross` is how
  `native` and `compose` apply wait for the nodes), `pirc-updater/src/participate.rs`
  (`pirc-updater native participate`, the node host's updater, and `install` renders it
  for a node-only same-user host), `backup::NodeHost` (the node's state snapshot on a node
  host), the Gateway's presence map and `manualUpdate`/`participant` in
  `GET /api/updates`, and the About page's line for a node updated by hand with the release
  link. The Gateway and the node still do not read the envelope's body (P69).
- **Tests.** Unit: `cross/tests.rs` (the order, a failure, a lost member, the 14 days from the
  commit, the eligibility), `participate/tests.rs` (every step, a lost link, rollback, catch-up, refusal),
  native and compose apply with a recording `Cross`, the Gateway's relay and presence, the
  client and the app. Conformance, with the real executables (`tests/participants.rs`: the
  Gateway and a node from the build, the coordinator and a participant on two roots and
  two state directories, a `systemctl` per host that records what is asked while the test
  restarts the real processes): a plan across both hosts with the participant killed and
  restarted mid-plan and the Gateway restarted by the swap; a participant lost after it
  swapped (the plan rolls back, and the node host puts its release and state back under the
  same plan ID when it returns); an offline node updated when its participant returns; a
  node away for more than 14 days left alone. Not recorded in snapshots.
- **Two-host systemd/launchd scenario in `native-update.yml`.** Feasible on Linux in
  same-user mode (a second `systemd --user` install under another root, state directory
  and unit names on the same runner), not done here: it adds a second node and a second
  updater service to `scripts/native-update/linux.sh` and repeats what the conformance
  test above checks with the service manager's own restarts. macOS (launchd) would need a
  second set of labels as well. Worth adding if the service manager's part (a node
  restarted by its own updater) proves fragile.
- **Left for the owner.** Whether the "new approval after 14 days" is the next approved
  plan taking the node along (built) or a screen of its own; system-mode node hosts.

**Step 6 is done for M10 (2026-12-15).** Its done-when holds except the node-host cases (an
offline node with a protocol change, an unsupported node), which belong to the participants
moved before 0.11.0 (P66).

Still to do for 6a: participants on node hosts (the plan across hosts, the
update-only link, offline nodes updated on reconnect). They leave M10 (P66, 2026-12-14)
but stay a **release gate for 0.11.0**: the updater envelope that the participants
design says "ships in 0.11.0" did not exist when this was written (only `v0.11.0-dev.1` is tagged; it was built on
2026-12-16, see above), and it must be in 0.11.0, or every 0.11.0 node lacks it. Its shape and
the version window it is accepted across are decided first, by the owner; then the
envelope and the participants are built and tested with the checks listed under
**After M10, before 0.11.0** below.

**6b Bound management grants (P48).** Updates and exports (M13) both need an
approval for one exact thing, so the management grant
([native management authorization](../docs/architecture/native-management.md)) gains
an optional `binding`: a kind (`update_plan`, `export_selection`), the digest of the
bound object and a display summary written by the Gateway from the stored object
(never from client text). The approval screen shows that summary; the grant can be
claimed once and is valid only for a request whose object has the same digest. A
grant without a binding works as today. **Acceptance:** M10B tests the binding at
the API level and the approval screen with widget tests (it was built in M6); the
real browser approval is accepted in M11, where the Web build ships.

_Implemented as (the mechanism; no update plan or export exists yet):_ the Gateway
grants live in memory, so there is no schema change and no migration.
`crates/pirc-gateway/src/management/binding.rs` holds the mechanism; a Gateway
feature that owns a stored object implements `BoundObject` (kind, digest,
display summary) and calls `create_bound` to open the request and `redeem_bound`
to spend the grant. A request body never carries a binding: `POST
/api/native-management/requests` still refuses unknown fields, and the two bound
capabilities (`updates:apply`, `exports:create`) cannot be asked for without an
object (`400`). The kind fixes the one capability the grant carries. Choices the
plan left open:

- **Digest.** SHA-256 in lower-case hex of the object's canonical JSON (keys
  sorted, integral numbers as integers: the Gateway's `payload_hash`, the form that
  identifies a command), or any 64-hex digest another component computed (the
  update plan digest of step 6.2, which the coordinator owns; its encoding is
  decided with 6a, not here). The kind is compared as well, so the same bytes under
  another kind never match.
- **Summary.** Written by the producer from the stored object. At most 1000
  characters and 16 lines, plain text, no control characters except line breaks and
  no direction, zero-width or tag characters. A summary that breaks a rule is
  **refused (an internal error, logged), not shortened**, so the owner never
  approves text that differs from what the object produced. The App also shows
  hidden characters as escapes and renders the text without Markdown, HTML or links.
- **Where the check sits.** The browser sees `binding` on the request
  (`GET`, `approve`, `deny`). The claim by the requesting device must name the
  digest it saw (`digest`, required for a bound request and refused for an
  ordinary one; a wrong digest is `409` and uses nothing up). The grant then works
  only through `redeem_bound(owner, device, token, object)`, the call the consent
  token exchange (items 2 and 3) makes with the plan it holds: it needs a live
  grant of that owner and device whose binding has the same kind and digest, and
  **spends it** (the request ends as `used`). A different object is `409` and
  leaves the grant as it was; an expired, revoked or already used grant is `403`.
  A bound grant is never accepted as `X-Pirc-Management` on any route, and an
  ordinary grant is never accepted for an object. Lifetimes are those of an
  ordinary grant (request 5 minutes, grant 15 minutes); the 15-minute and
  chosen-deadline lifetimes of the consent token (item 3) belong to that token.
- **App.** The approval screen shows the kind, the summary and the first 16
  characters of the digest. A bound capability without a binding, or a kind this
  version does not know, is not offered for approval.

Progress: the binding is built and tested at the API level (Gateway, Dart client)
and with App widget tests. The update plan producer and the consent exchange came
with 6a (2026-12-13). Still to do for 6b: the real browser approval (M11).

An installation without a registered updater uses M10A guidance. In system mode,
Gateway and Node processes have no write access to their binaries; in same-user
mode they do (see above). A separately managed
updater restricted to the registered service and paths survives a service restart
and resumes from durable state after its own restart. The update drain is an
explicit protocol. A standalone `SIGTERM` or manual `docker compose up -d` does
not imply the coordinated drain or rollback guarantees.

Store one immutable plan per attempt and allow only one active plan per
installation: update ID, owner approval, component set, current and target
versions, artifact digests, and separately recorded snapshot IDs and per-host
receipts. Keep the coordinator's journal and the participating updaters'
state **outside the state that a rollback restores**. After an unknown outcome
reload these records and reconcile the existing update; do not start a second one.

States (stored and shown to clients with Activity entries):
`available → preparing → ready → consented → waiting_idle → draining → backing_up →
swapping → restarting → migrating → all_healthy → committed → resuming → done`.
`preparing` downloads, verifies and preflights before the owner is asked (P44), so
the consent sheet describes a plan that is ready to run.
Before `swapping`, a failed attempt aborts and removes the drain fence. Between
`swapping` and `committed`, finish the same verified plan or roll back all changed
hosts; show `recovery_required` if any outcome is unknown. `committed` is a durable
decision written only after all required participants report target health while
still fenced. After it, retry resume and reporting as needed, but do not
automatically restore a snapshot once new writes may have occurred.

1. **Prepare (before consent, P44).** When the owner opens the update sheet, the
   coordinator builds the plan: each host's updater fetches the release itself
   (step 0 checks), downloads its asset and checks size and SHA-256 from
   `pirc-release.json`; Docker pulls each image by the digest in that file, never
   by tag. Remote nodes download when their participant receives the plan and
   report ready or a reason. Preflight then checks disk space, updater enrollment,
   previous binaries and migration support for every required host. Required hosts
   (P38): when the target changes the node protocol or a node schema, the Gateway
   and every registered, non-retired node; an offline or unsupported one blocks the
   plan. Otherwise, the Gateway host and the online nodes; offline nodes are named
   with a warning and are updated by their participant when they reconnect. No host
   is silently omitted. Nothing is stopped or changed while preparing.
2. **Consent.** The owner approves the ready plan (its digest: update ID, target
   version, host set, artifact digests). Mechanism (P37, P48): a management grant
   bound to the plan digest (6b), approved by the owner in the browser and
   exchanged once for a consent token. The sheet shows the target version, its
   summary and advisories, the estimated downtime, the nodes that will update, and
   what stops: runs that are waiting, side-panel terminals, background tasks and
   browsers that a restart ends. The owner also chooses here what happens if
   draining takes longer than its limit: wait up to a chosen extra time, stop at
   the next tool boundary, or cancel. Choices: **Update now**, **Update when idle**
   (with a deadline, default 24 hours), **Not now**. An ordinary paired device
   session or pot cannot authorize it. Threat model (P37): this stops mistakes,
   stale plans and arbitrary commands over the Gateway connection. It does not
   defend against an already compromised Gateway, which controls pots and nodes
   anyway; such a Gateway can at most start an update to a release that passes the
   updater's own GitHub checks. Within the waiting period (P28, P54) the sheet
   offers only **Update now**, opened from About and never from a banner or an
   advisory: it states how many hours ago the release was published and the hours
   this release waits (48, or 24 for a security fix, as the plan carries them), so
   a mistaken release can be withdrawn, and asks for a second confirmation before
   the browser approval. **Update when idle** appears once the waiting period has
   ended.
3. **When the token is checked (P44).** The token must be valid when draining
   starts: within 15 minutes for **Update now**, or before the chosen deadline for
   **Update when idle**. If the deadline passes before the installation is idle,
   the plan expires and nothing has changed. Once draining has started, the same
   plan runs to `done` or rolls back without asking again. Just before draining,
   the coordinator re-reads the index (a withdrawn release stops here) and checks
   that the prepared plan is unchanged. An offline node that reconnects later is
   updated under the same consent for 14 days after `committed`; after that it
   needs a new approval. It re-reads the index first and never applies a
   withdrawn release.
4. **Drain.** The Gateway stops starting new runs, wakes and scheduled runs (they stay
   queued; nothing is dropped and nothing is re-sent through another path, N8), and
   waits until each run in progress ends its current reply. Default limit 10
   minutes; then it applies the choice made at consent. The owner can cancel at any
   time before backing up.
5. **Back up.** After every host acknowledges the drain fence, copy Gateway and
   Node databases through the SQLite backup API, plus the
   state files of [Backup and recovery](../docs/deploy/backup-and-recovery.md), into a
   `snapshot` bundle (step 4), without transcripts and uploads unless the release
   declares it rewrites them (P51). Verify integrity and restorability before swapping
   any host. Keep the last three snapshots and never prune one used by an open plan.
6. **Swap and restart** through the service manager (systemd unit, launchd agent) or,
   for Docker, by the updater recreating the pirc services of its Compose project;
   the process never replaces itself while running.
7. **Migrate, check health, commit, resume.** Replacement processes start fenced
   and run migrations. Verify target versions, schema, health and required
   Gateway–Node links before committing. Then release queued work in its original
   order; clients reconnect and get "Updated to X".
8. **Roll back before commit.** On failure that cannot safely finish the plan,
   restore old binaries or digests and the verified pre-update state on every
   changed participant. Unchanged hosts stay fenced until those participants
   confirm old-version health. If a host disappears mid-update, keep work fenced
   and show explicit recovery state; do not resume a mixed installation.

What survives without extra work: session transcripts on the nodes are the source of
truth and replies in progress finished while draining, so no model state has to be
serialized. What does not survive: processes the restart ends; the consent sheet
names them.

**Done when:** tests on Linux CI (native and Compose) and macOS (native) update a
Gateway and Node between two local builds, with a reply in progress, a queued
wake and a schedule due during the update, and show all three complete once.
Tests also cover an offline Node with a protocol change (blocks before drain), an
unsupported Node (a registered node without a participant blocks a protocol- or
schema-changing update), a withdrawal
before and after draining started, a token expiring before draining and an
**Update when idle** deadline passing (plan expires, nothing changed), a mismatched
plan digest, the updater updating itself and falling back, a failing migration, and a killed updater or host after drain,
backup, swap, migration and commit. Verify that recovery follows the same update
ID, no mixed-version installation processes work, pre-commit rollback preserves
data, and post-commit recovery does not discard new writes.

**After M10, before 0.11.0 (P66).** Moved out of M10's done-when on 2026-12-14; `v0.11.0`
is not tagged until they pass:

- the updater envelope (shape and version window decided by the owner on 2026-12-16,
  P69), built and shipped in the 0.11.0 binaries;
- the update-only node link between different node protocols;
- an offline Node without a protocol change updated on reconnect, and refused after
  14 days without a new approval;
- a participant lost after swapping;
- the plan across hosts with participants (preflight, swap and health on node hosts);
- the app installing its own Android update (P70, decided 2026-12-16): download from the
  GitHub release, size and SHA-256 checked against `pirc-release.json`, Android's package
  installer.

_Progress (P70, 2026-12-16):_ built and tested. **One arm64 APK**: release builds use
`--target-platform android-arm64 --split-debug-info` (symbols kept as the
`release-android-symbols` workflow artifact), a release build leaves out the plugins'
libraries for other ABIs, and `tool/verify_release.py` refuses an APK with any native code
outside `lib/arm64-v8a/`; the asset keeps the platform `android`. **The app installs its own
update**: Settings → About and updates → **Update the app** (Android, the standard build; not
Web, macOS or the Tailscale build) for the newest offer with exactly one `android` asset
newer than the app, a pre-release only while the Gateway offers them, never a withdrawn
version, only while the last good check is at most 24 hours old, and inside the waiting
period only after the P54 confirmation that shows the release's age. The download goes to
`cacheDir/updates/` through a plain HTTP client (no device token), from
`https://github.com/mozufu/pirc/releases/download/<tag>/<name>` with redirects only to the
five hosts `pirc-release-fetch` follows (HTTPS, no port, no user info, three at most), with
a size cap of the asset's `size`; the SHA-256 and size are checked before the file goes to
the installer, and a mismatch deletes it. The hand-over is a `PackageInstaller` session
(`setAppPackageName`, so only this app's package; no FileProvider URI and no read grant for
another app), with `REQUEST_INSTALL_PACKAGES`; "Install unknown apps" off sends the user to
the system setting and the update goes on when they are back; Android's answers (confirm,
cancelled, signature mismatch, incompatible, storage) are named in the page. The file is
deleted once handed over, and whatever is left is deleted when the app starts. **P71 (2026-12-16)**: the target is
not an offer but the newest release in the report whose release file has the Gateway's
`apiVersion` (`gateway.apiVersion`), newer than the app, with the Gateway's index entry,
GitHub facts and consistency check; it may be newer than the Gateway or the Gateway's own
version. The Gateway now keeps and reports the release file of its own version too (when
the index lists it and has not withdrawn it); `offers` stay for newer versions only, so
the Gateway never offers itself. Release CI refuses `X.Y.Z` (Z > 0) whose `apiVersion`
differs from the published `X.Y.0`'s.

## Step 7 — Release pipeline (M10A)

- **Owner setup first.** The dry run uses `mozufu/pirc` itself (P59). The owner
  enables immutable releases there; agents do not create repositories or change
  repository settings.
- **Precondition, checked first.** Confirm that immutable releases are enabled for
  `mozufu/pirc` and that a release there receives a release attestation. If either
  is missing, stop and ask the owner; the trust model of P28 is not built on a
  feature that is off.
- **Uploads only while a draft.** Nothing is uploaded after publishing (a later
  upload is refused and would not be covered by the attestation).
- **Release CI** builds from the tag. After the final assets exist (the APKs
  signed), it computes sizes and SHA-256, writes `pirc-release.json` (assets, image
  digests, API version, node protocol, migration paths; `images` may be empty in
  M10A) and `SHA256SUMS`; from the first release that ships Docker images, the
  workflow refuses to finish when an image it built has no digest in the file
  (P47), and uploads them with the assets to the draft release.
  It then downloads the draft's assets again and checks them against both files
  before the release is offered to the owner to publish. Actions in the release
  workflow are pinned to commit SHAs.
- **Index change (P39).** After the owner publishes the release, the owner
  runs `scripts/release-info.ts add-release <tag>`, which reads the release from the
  GitHub API (immutable flag, `published_at`, the hash of `pirc-release.json`) and
  adds the entry as `supported`; the commit goes to `main` as usual (P11). CI holds
  no permission to push to `main`. Until the index lists a version, it is not
  offered.
- **Advisories and withdrawals** without a new version are index commits
  (`add-advisory`, `retract-advisory`, `withdraw`); they take effect at each
  Gateway's next check.
- **Advisories for every ecosystem.** CI checks the Dart and Flutter packages, the
  Bun lockfile and the Android Gradle dependencies against known advisories, as
  `cargo deny` does for Rust (M9 step 8); allowed exceptions are recorded with a
  reason and an expiry date. Release builds install Dart packages with
  `--enforce-lockfile`, and the JavaScript install runs no package scripts the build
  does not need.
- **Pinned build inputs.** Gradle verifies its dependencies (verification metadata)
  and its own distribution (`distributionSha256Sum`); the JavaScript and WebAssembly
  bundled into the APK are built from a lockfile and checked like the other
  packages. each release's node carries a minimum Chromium version (a constant
  in the source, raised by the owner when a Chromium fix matters, and listed as
  `chromiumMinimum` in `pirc-release.json` for display); a node whose host Chromium
  is older does not start it (P53): browser tools fail with the reason,
  About shows it, and the node keeps working otherwise.
  _Implemented as:_ `CHROMIUM_MINIMUM` in
  `crates/pirc-node/src/browser/chromium_version.rs` (131.0.6778.0, the value of the
  test fixtures; the one declaration under `crates/pirc-node/src/`, which the release
  workflow reads). The node reads `<chromium> --version` before it starts a browser
  (no second launch; cached per executable file) and compares the four numbers one by
  one. **A version that cannot be read is treated as too old** (fail closed: nothing
  shows the minimum is met); the reason tells the owner to point
  `PIRC_BROWSER_EXECUTABLE` at the binary itself. The node adds
  `chromium: { minimum, version?, status }` to its host report (optional and lenient,
  so no `NODE_PROTOCOL_VERSION` bump), `GET /api/updates` lists it per node, and About
  shows it. The status follows a Chromium installed or upgraded while the node stays
  connected: the node looks at the executable every hour (`CHROMIUM_RECHECK_MS`; a
  `stat`, with `--version` run only when the file changed) and whenever a launch check
  read the version anew, and sends the report again only when the Chromium part
  changed. It travels as an optional `host` field of the existing `heartbeat` frame:
  no new message type, so no bump; a Gateway of protocol 22 without the field reads it
  as a plain heartbeat, and a node without it simply never sends one. The Gateway
  checks it as the registration's, replaces only the stored Chromium status, ignores a
  report that is not valid without closing the link, and sends `updates_changed` so an
  open About page reads again. Brave's `--version` is its own number, so it can pass although its Chromium
  is older. `web_read` page reads are gated too (P53), by the same check, since each starts the same Chromium.
- `releasing.md` gains: the precondition, enabling immutable releases, lightweight
  release tags, `gh release verify <tag>` as the owner's manual check, when to add
  an advisory, how to withdraw a release, and that a release published by mistake
  is withdrawn, never edited.
- _Linux archives (2026-12-11, P62):_ a release also ships
  `pirc-v<version>-linux-x86_64.tar.gz` and `pirc-v<version>-linux-arm64.tar.gz`
  (platforms `linux-x86_64` and `linux-arm64` in `pirc-release.json`), laid out like
  the macOS archive (`bin/`, `share/pirc/web`, notices, `RELEASE.txt`, `BUILD.json`)
  and built with `PIRC_INSTALL_KIND=archive`. `linux-archives.yml` builds each on a
  native runner (`ubuntu-24.04`, `ubuntu-24.04-arm`) with cargo and rustc from the
  official Rust image on Debian 12, pinned by digest, so the binaries need glibc 2.36
  or newer; the build fails when a binary needs a higher `GLIBC_` symbol version. The
  Web bundle is built once, by the macOS job: the Linux jobs unpack its `pirc-web`
  archive instead of running Flutter, so all three archives carry the same bytes. The
  smoke test runs both binaries on the runner (Ubuntu 24.04), outside the build
  container. Release CI calls the workflow; run by hand on `main` it builds the same
  archives as workflow artifacts and creates no release. Unpacking and the systemd
  unit for these archives belong to step 6a.

**Done when:** a dry run in `mozufu/pirc` (P59) publishes an immutable pre-release
with its Docker images listed (P67) whose attestation verifies with `gh release verify`; the re-download check catches a replaced draft asset;
`add-release` refuses a mutable release; each edit command refuses to write an
invalid index and `release-info.ts check` refuses one (P45); a
withdrawn version stops being offered at the next check. M10A can then be accepted
without M10B.

**Progress (2026-12-10).** Built: the release file and `SHA256SUMS`, the draft-only
upload with the re-download check, P47, install hygiene, advisories for Dart, Bun and
Gradle with Gradle verification, P53 and P56. `v0.11.0-dev.1` went through Release CI
and was published as a pre-release with immutable releases off. Left for
`0.11.0-dev.2` after the owner enables immutable releases: `gh release verify`,
`add-release` on the real release, a replaced draft asset caught by `verify-draft`,
and a withdrawn version no longer offered.

**Progress (2026-12-15): M10A's done-when is met.** `v0.11.0-dev.2` (tag on `b1defec2`) went
through Release CI with the Docker images (P67, run 49520456164) and was published as an
immutable pre-release; `gh release verify` passed. `verify-draft` caught a replaced draft
asset before that (run 49375188519) and passed on the fresh draft (run 49529533316).
`add-release` added it to the index (`0caa0ed6`) and refused the mutable `v0.11.0-dev.1`;
every edit command and `check` refused an invalid index without writing. A Gateway
reporting `0.11.0-dev.1`, pointed at a local relay that served a copy of the index and
passed the real release through, offered `0.11.0-dev.2` with pre-releases on and offered
nothing after `withdraw` on that copy; the published index was not withdrawn. The
checklist with the evidence is in `docs/development/releasing.md` (Dry run).

**Not in M10:** installing the Android APK from inside the app (before 0.11.0 instead, P70), delta updates,
automatic updates without consent, updating Nix installations, a Docker image for
coding nodes, Docker on macOS or Windows hosts.
