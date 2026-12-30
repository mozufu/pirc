# Versioning and releases

## One product version

The root `package.json` is the product version authority. Gateway, chat, node, web, the Flutter Android app, and Nix packages share its release version ([Version format](#version-format-and-stages)). Rust binaries read the Cargo workspace version; the web manifest, Cargo workspace/lockfile, and Flutter app manifest are synchronized by `bun run version:bump <version>`. The Flutter app's `apps/app/pubspec.yaml` is the sole Android version metadata source: its version must match the product version, and its `+<build>` number is the Android `versionCode`, incremented once for every product release (a staged one included) whether or not that release includes an APK. Never reuse a published version or Android build number.

Only release commits bump versions. Normal feature/fix commits update `CHANGELOG.md` under **Unreleased** when they affect users. Document impact and migration, not an exhaustive git log. Do not fabricate historical releases.

| Change                                               | Before 1.0                       | From 1.0                |
| ---------------------------------------------------- | -------------------------------- | ----------------------- |
| Compatible fixes, security fixes, small improvements | PATCH                            | PATCH                   |
| New functionality                                    | MINOR                            | MINOR                   |
| Breaking changes or required migration               | MINOR + explicit migration notes | MAJOR + migration notes |
| Docs/tests/internal refactors only                   | No release required              | No release required     |

The oldest host Chromium a release's node starts (P53) is `CHROMIUM_MINIMUM` in `crates/pirc-node/src/browser/chromium_version.rs`, the only declaration of that name under `crates/pirc-node/src/`. Raise it in a normal commit, with a changelog line, when a Chromium fix matters. The release's `pirc-release.json` lists the same value as `chromiumMinimum`; the release workflow reads it from that declaration (a string literal of one to four dot-separated numbers, on one line), so a release never lists a value the node does not enforce.

Versions are `MAJOR.MINOR.PATCH`, optionally with a stage ([Version format](#version-format-and-stages)), and tags are lightweight `v<version>` tags (see [Release tags](#release-tags)). A batch uses the highest required bump. Conventional Commits help identify changes, but release notes are reviewed by a human/agent, not copied automatically from commit subjects. Start 1.0 when ready to promise a stable compatibility contract.

## Version format and stages

The owner decided (P56) that a release version has exactly one of these forms:

| Form                        | Example          | Meaning                 |
| --------------------------- | ---------------- | ----------------------- |
| `MAJOR.MINOR.PATCH`         | `0.11.0`         | stable release          |
| `MAJOR.MINOR.PATCH-dev.N`   | `0.11.0-dev.1`   | development pre-release |
| `MAJOR.MINOR.PATCH-alpha.N` | `0.11.0-alpha.1` | alpha pre-release       |
| `MAJOR.MINOR.PATCH-beta.N`  | `0.11.0-beta.1`  | beta pre-release        |
| `MAJOR.MINOR.PATCH-rc.N`    | `0.11.0-rc.1`    | release candidate       |

Every number has no leading zeros (and at most nine digits); `N` is a positive integer. Nothing else is a version: `0.11.0-dev`, `0.11.0-dev.0`, `0.11.0-dev.01`, `0.11.0-foo.1`, `0.11.0-rc.1.2`, `v0.11.0` and build metadata (`0.11.0+x`) are all refused, by `scripts/version.ts` (`parseVersion`), by `pirc-release-info` (Rust: the Gateway, the updater, the validator) and by `ReleaseVersion` in `packages/pirc_client` (the apps). The three read the same cases in `fixtures/release-info/cases.json`.

**Order.** Compare `MAJOR.MINOR.PATCH` numerically. For equal numbers a stable version is newer than any staged one; among staged versions the stage decides, in the order **dev < alpha < beta < rc** (an explicit order: plain SemVer compares identifiers alphabetically and would put `dev` after `beta`, so no generic SemVer comparator is used), then `N` numerically:

```
0.10.0 < 0.11.0-dev.1 < 0.11.0-dev.128 < 0.11.0-alpha.1 < 0.11.0-beta.1 < 0.11.0-rc.1 < 0.11.0 < 0.11.1-dev.1
```

`bun run version:bump <version>` refuses a version that does not rise by this order, so a stage never goes backwards and the stable release is never followed by a stage of itself.

**Pre-release flag.** A staged version is published on GitHub as a **pre-release**, a stable one is not, and the index entry's `prerelease` field equals GitHub's flag (P52). Both come from the version: `scripts/release-ci.ts draft` adds `--prerelease` to `gh release create` for a staged version only, `scripts/release-info.ts add-release` writes the field from the version and refuses a release whose GitHub flag disagrees, and the index parser refuses an entry whose `prerelease` does not match its version. Gateways offer a pre-release only with **Also offer pre-releases** on; an installation already on a staged version is offered the next stable version.

**Android build number.** `apps/app/pubspec.yaml` reads `version: <version>+<build>`; Flutter makes the part before `+` the Android `versionName` (so `0.11.0-dev.1` is shown as it is) and `<build>` the `versionCode`. `<build>` is a counter that every bump raises by one, whatever the stage, and a bump must raise the version, so the `versionCode` rises along the whole sequence (`0.11.0-dev.1`, ..., `-rc.1`, `0.11.0`, ...) in the order the versions are cut. The code does not encode the version; a number once used is never reused, even for a version that is withdrawn.

**Changelog.** A staged version has its own dated section, `## [0.11.0-dev.1] - 2026-12-09` (the version exactly as in the tag, without `v`), and `release-ci.ts prepare` refuses a tag whose version has no such non-empty section. It lists the changes since the previous version; the section of the stable release lists everything that changed since the previous stable release (copy from the sections of its stages), because that is what a user updating from the last stable version reads. Stage sections stay in the file.

**Cutting a staged version.** Follow the [release checklist](#release-checklist); for `0.11.0-dev.N`:

```sh
# 1. CHANGELOG.md: move the reviewed Unreleased entries to "## [0.11.0-dev.N] - YYYY-MM-DD"
bun run version:bump 0.11.0-dev.N        # also raises the Android build number by one
cargo update --workspace
bun run version:check
# refresh cargoHash in nix/package.nix (checklist step 3), then
bun run check
git add -A && git commit -m "chore(repo/release): release v0.11.0-dev.N"
git push origin main                      # wait for Check and Client on this exact commit
git tag v0.11.0-dev.N <commit>            # lightweight, no -a / -s
git push origin v0.11.0-dev.N             # starts Release CI: a draft, created with --prerelease
```

Publishing the draft in GitHub gives an immutable **pre-release**; then add it to the index (`bun scripts/release-info.ts add-release v0.11.0-dev.N`), which records `prerelease: true`. The schema fixtures of [Recording the fixtures](#recording-the-fixtures) are recorded for every release from 0.11.0 on, a staged one included, named with its version.

## Release tags

Release tags are **lightweight** (P54) and are `v<version>`, a stage included (`v0.11.0-rc.1`): `git tag v<version> <commit>`, then `git push origin v<version>`; the tag is only a name for the commit. `release-ci.ts prepare` refuses an annotated tag (`git cat-file -t refs/tags/<tag>` must say `commit`), refuses a tag that is not `v<version>` of the committed version, and refuses a commit that is not in `origin/main`. Never move or delete a pushed release tag; with immutable releases a tag that belonged to a published release can no longer be reused.

## Independent compatibility counters

- `NODE_PROTOCOL_VERSION` changes only for incompatible gateway/node transport changes. Such upgrades require all nodes and the gateway to move together.
- SQLite schemas keep their own version numbers (`user_version`), and each schema change moves one of them up by one (see [Schema migrations](#schema-migrations)). A product version does not imply rollback compatibility; back up state before upgrades.
- Android `versionCode` is an install/update counter, not a version (see [Version format](#version-format-and-stages)).

## Schema migrations

The Gateway database (`crates/pirc-gateway/src/db/schema.rs`) and the node store (`crates/pirc-node/src/store/schema.rs`) each describe their schema for the runner in `crates/pirc-migrations`: the `user_version` the build writes (`SCHEMA_VERSION`), the SQL of a new database, and numbered steps, each from one version to the next. Opening a database creates it, steps it up one transaction per step, or refuses it: a schema newer than the build (there is no step down), one older than the oldest step, or tables without a version. A step that fails leaves the database at the version before it.

**Until 0.11.0** pirc starts from fresh state (P5). The steps that exist today (the Gateway's from 1121, the node's from 2102) only carry unreleased development databases forward.

**At 0.11.0 the steps collapse into one baseline per database (P50):**

1. Before changing anything, record each database's fixture as it is (see [Recording the fixtures](#recording-the-fixtures)) to `fixtures/schema/gateway/before-baseline.sql` and `fixtures/schema/node/before-baseline.sql`.
2. Keep the existing `SCHEMA_VERSION` and the exact SQL order and text of each fresh database. The Gateway's `fresh` list runs `SCHEMA` followed by the steps; include each step once, in order, when consolidating that list. The node's `SCHEMA` already includes its steps (`pot_gate.sql`, `pot_browser.sql`, `queued_messages.sql`); do not append them again.
3. Delete the step files, their version constants, their `Step` entries (leaving `steps: &[]`, and the Gateway's `fresh: &[SCHEMA]`), and every test that builds an old development schema: in `db/tests/fixtures.rs` and `store/tests/fixtures.rs` the `OLDEST_ROWS` constant, `the_steps_run_from_the_oldest_schema_without_a_gap` and the synthetic step-up test, and the per-step tests in `db/tests.rs` and `store/tests.rs`.
4. In a disposable release checkout, move the other SQL fixtures outside both fixture directories **before** comparing. `fixture::files` reads every `.sql` file, and a baseline without steps cannot open older versions. Leave only `before-baseline.sql` in each directory. Run `recorded_release_fixtures_step_up_to_the_current_schema` in both crates. It opens that pre-change fixture with the new code and compares it with a fresh database. Record the final 0.11.0 fixtures, remove the temporary pair, retain current-version full coverage and retire obsolete pre-release fixtures. Rerun the fixture suites and update the paragraph above.
5. In the 0.11.0 CHANGELOG section, say under Upgrade notes that state from a 0.11.0 pre-release (dev, alpha, beta or rc) is not carried to 0.11.0: those installations start fresh, as 0.10.x does. Staged versions are not releases (owner, 2026-12-11).

A database below the baseline is then refused as one from an earlier release, which tells the user to start fresh. That covers 0.10.x and earlier and every 0.11.0 pre-release.

**After 0.11.0, every schema change** to either database (P24):

1. Adds a step file, a `Step { from: <previous version>, sql }` at the end of `steps`, and the same SQL at the end of the new-database SQL (the Gateway appends the step file to `fresh`; the node adds it to the end of `SCHEMA`), and raises `SCHEMA_VERSION` by one. The new-database SQL runs the step's own text, so the two schemas match to the letter. A change never edits a released step or the baseline.
2. Is forward only. A build refuses a database newer than its own schema, so a rollback restores the snapshot taken before the update.
3. Leaves transactions to the runner. The step's SQL does not begin or commit a transaction and does not set `user_version`. The runner turns foreign keys off for the step, so a table is rebuilt the way SQLite documents it (create `<table>_next`, copy the rows, drop the table, rename `<table>_next`) without deleting rows through `ON DELETE CASCADE`. It fails the step if `PRAGMA foreign_key_check` then finds more rows without their parent than before the step.
4. Passes `recorded_release_fixtures_step_up_to_the_current_schema` for each database against every recorded fixture. The stepped-up database must have the same schema as a new one, pass SQLite's integrity and foreign-key checks, keep every table, and keep each table's rows and their values in the columns the fixture had (new rowids and new columns do not count), and no `AUTOINCREMENT` counter may go down. A step that rewrites or deletes rows on purpose, or drops a table, names the table in `REWRITTEN` (the Gateway: `rewritten`, by the version the step starts from) in that test file and adds a test of its own for what it changes.
5. Extends `db/tests/fixture_rows.sql` or `store/tests/fixture_rows.sql` when it adds a table or column whose rows the next release's fixture should keep. The rows must fit the current schema and give every table at least one; `record_the_current_schema_fixture` checks that on every test run.

A release file's `schema.<component>.from` lists every version the build opens, from its oldest step to `SCHEMA_VERSION`. Dropping old steps (raising the oldest version) ends updates from those versions. Name the release they must update through first in the changelog, change the message for a database below the oldest step (`Error::Older` in each `schema.rs`) from "start fresh" to that release, and delete the fixtures whose `user_version` is below the new oldest step.

### Recording the fixtures

A fixture is a database written down as SQL text (`pirc_migrations::fixture::dump`), built from a new database and the made-up rows in `fixture_rows.sql`, never from a real installation. Every release from 0.11.0 on records both: `fixtures/schema/gateway/<version>.sql` and `fixtures/schema/node/<version>.sql`, with `<version>` the release's version. Run from the repository root, on the release tree after the version bump (release checklist step 3):

```sh
PIRC_RECORD_GATEWAY_FIXTURE="$PWD/fixtures/schema/gateway/<version>.sql" cargo test --locked -p pirc-gateway --bins db::tests::fixtures::record_the_current_schema_fixture -- --exact
PIRC_RECORD_NODE_FIXTURE="$PWD/fixtures/schema/node/<version>.sql" cargo test --locked -p pirc-node --lib store::tests::fixtures::record_the_current_schema_fixture -- --exact
```

Check that each command reports `1 passed` and wrote its file, and commit the fixtures with the release. The test creates the folder if needed and refuses to overwrite a file: a recorded fixture is never changed afterwards.

Release CI refuses a release without both files of its version at the current schema.

Every schema version also needs a fixture with a row in every table, so that the step after it cannot lose rows unnoticed: `a_recorded_fixture_covers_every_table_of_the_current_schema` fails without one, for each database. A change that raises `SCHEMA_VERSION` adds a row for each new table to `fixture_rows.sql` and records `full-<schema version>.sql` with the commands above, using that name instead of `<version>.sql`.

## Release checklist

1. Confirm the target repository/branch, clean working tree, release scope, and available platform validation. Check remote tags/releases first.
   For `0.11.0` itself (not its pre-releases): stop unless the node-host participants and the updater envelope are built and tested (P66) and the app installs its own Android update (P70) ([updates.md](../../plans/updates.md) "After M10, before 0.11.0"); a 0.11.0 without the envelope cannot be fixed later, because its nodes would lack it.
2. Review **Unreleased**, move its entries to `## [<version>] - YYYY-MM-DD`, and leave an empty Unreleased section. Include breaking changes, migration instructions, security notes, and known limits. Do not backdate a release or describe unverified platform builds as tested.
3. Run `bun run version:bump <version>`, then `cargo update --workspace` (the Rust workspace in `crates/` shares the version) and `bun run version:check`. The helper also increments the Flutter manifest's Android build number and updates the app's displayed version. Review the diff: dependency resolutions must not change merely to release. The version lines in `Cargo.lock` change the vendored dependency set, so refresh `cargoHash` in `nix/package.nix` too (build `.#pirc-gateway.cargoDeps` and take the hash it reports); CI's Nix job fails until it matches. From 0.11.0 on, record the schema fixtures now ([Recording the fixtures](#recording-the-fixtures)). A patch release (`X.Y.Z` with Z > 0, pre-releases included) keeps the `API_VERSION` of its minor line: Release CI refuses it when the published `vX.Y.0` has another `apiVersion` ([API version within a minor line](#release-files-and-the-draft)); raise `API_VERSION` only in a new minor.
4. Run `bun run check`. For Nix changes run `nixfmt --check nix/package.nix` and syntax/evaluation checks as available. If publishing an APK, run the Flutter analysis and Android JVM tests, build the `standard` and `tailscale` release APKs the way the workflow does (`--target-platform android-arm64 --split-debug-info=<dir>`), and use the established signing identity; never substitute a debug APK for a signed release. Geometry-dependent Flutter widget tests require Arial/Menlo and are not run by the Linux Client workflow; validate those on macOS when they are in scope.
5. Review and commit only release-owned changes with `chore(repo/release): release v<version>`.
6. Build/package only from the committed, clean tree. For local macOS ARM64 assets, install a native Rust toolchain and Apple command-line tools, set `PIRC_RELEASE_CARGO` to cargo's absolute path, set `PIRC_RELEASE_FLUTTER` to the pinned Flutter 3.44.4 SDK's `flutter` executable (absolute path; the commit the Client workflow checks out), then run `bun scripts/package-release.ts` (requires Python 3). It exports the committed tree with `git archive`, resolves the Dart workspace from `pubspec.lock` (`flutter pub get --enforce-lockfile`), builds the Web bundle with `apps/app/tool/build_web.sh` and rebuilds the native binaries in a fresh directory, checks versions and native dependencies, then writes archives/checksums under ignored `dist/releases/`. `BUILD.json` records the commit, Rust/Cargo/Bun/Flutter versions, binary byte counts and commit epoch; tar/gzip metadata is normalized. This does not promise byte-identical compiler output across hosts. Inspect archive contents and smoke-test extracted binaries. Never include local config, state, credentials, or host-specific deployment notes. The Linux archives are built by CI only ([Native Linux archives](#native-linux-archives)); try that build on `main` before tagging.
7. Push the release commit to `main` without force, then wait for that exact commit’s **Check** and **Client** workflows to pass. Only then create and push its lightweight `v<version>` tag ([Release tags](#release-tags)); this starts Release CI. If the remote moved, reconcile and test again before tagging. Do not push a new commit and its tag together: Release CI requires completed checks. **Client** runs on a push only when the commit touches the app or its packages; when the release commit does not (for example a commit that only refreshes `cargoHash`), start it on `main` by hand with `gh workflow run client.yml --ref main` while that commit is the tip of `main`. Release CI accepts a push run or a run started by hand on `main`, and the newest run for the commit counts. **Check** runs the Rust tests on macOS too, on `main` and by hand; when GitHub never assigns that runner, repeat it with `gh run rerun <run-id> --failed`.
8. Review the **draft** created by Release CI; CI has already re-downloaded its assets and checked them (see [Release files and the draft](#release-files-and-the-draft)). For a manual release, create a draft for the existing tag (`--verify-tag`) with the reviewed changelog entry and intended assets, including `pirc-release.json` and `SHA256SUMS` (written by `bun scripts/release-ci.ts manifest` over the final assets in `dist/ci/assets`), and run `scripts/release-ci.ts verify-draft` on it. Verify asset names, tag commit and release notes, then publish. Do not silently replace published assets/tags; a release published by mistake is [withdrawn, never edited](#withdrawing-a-release).
9. After publishing, check the release with `gh release verify <tag>`, then add it to the index ([After publishing](#after-publishing-the-index-advisories-and-withdrawals)). Verify the public release URL and uploaded assets; report any skipped platforms/checks. Publishing a release does not deploy it to running hosts.

## Native macOS archive

Packaging needs Python 3.11 or newer. `scripts/crate-notices.py` reads the
vendored manifests and verifies a file inventory against every external
package in `Cargo.lock`. It preserves nested notices and uses standard MIT
terms when the crate offers MIT but ships no text. Check upstream copyright
lines when updating such crates: the collector uses the published revision
where recorded, otherwise the manifest authors. Missing attribution or
unsupported terms stop the build. The Linux archives, Rust images and Nix
packages use the same collector. To recheck an unpacked archive, run
`python3 -I scripts/crate-notices.py Cargo.lock <archive>/third-party-notices/rust`.

When porting code, add the source and its terms to
`apps/app/assets/PORTED-NOTICES.txt`. The app registers this asset on its
licence page. Release checks compare it with the built app's copy and the
one under `third-party-notices/` in each native archive.

The native archive includes three executables (`pirc-gateway`, `pirc-node` and `pirc-updater`, which updates a native install; plans/updates.md step 6a), web static files, documentation, the project’s AGPL-3.0-only `LICENSE` and third-party notices from locked Cargo dependencies and the Flutter Web build (its `NOTICES` and the mirrored fonts' license). The standalone web archive also includes `LICENSE` alongside its separate third-party notices. Nix packages install the project license under `share/licenses/`. Chat is `pirc-node chat`. There are no launch wrappers, Playwright runtime package, Bun/Node runtime or JS sidecar. Bun runs only the release and check scripts; the web assets are the Flutter Web build of `apps/app`. Embedded browser scripts retain their Apache notices. Chromium is **not** bundled: install a compatible Chromium/Chrome separately and configure `PIRC_BROWSER_EXECUTABLE`; optional recording needs ffmpeg. The built-in macOS sandbox uses `/usr/bin/sandbox-exec`. The gateway requires the usual authenticated reverse proxy; web assets are served by that proxy (not embedded by the gateway).

These local binaries are not Developer ID signed or notarized. This archive is macOS ARM64 only; the Linux archives are [below](#native-linux-archives) and the Android APK is a separate asset. Source archives remain available from GitHub, and Nix packaging remains supported. Read [deployment documentation](../deploy/README.md) and [upgrades](../deploy/upgrades.md) before running them.

## macOS app

`pirc-app-v<version>-macos-arm64.zip` is the client for Apple silicon Macs (P74). It is
**ad-hoc signed, not Developer ID signed and not notarized**, and no certificate or signing
secret is set up for it. Its integrity rests on what every asset has (P28): the immutable
release, its attestation and `SHA256SUMS`. [pirc for macOS](../deploy/macos-app.md) tells a
user how to verify and open it.

`scripts/package-macos-app.ts` makes it, in the release's native macOS job and in the
**Client** workflow's `macos` job, both with Xcode 26.0.1 and the pinned Flutter: a clean
`flutter build macos --release`, `ditto -c -k --keepParent` into the zip (without extended
attributes), and checks of what unpacks from it: `Info.plist` has the release version and
build number, `codesign --verify --deep --strict` passes, every program is arm64, ad-hoc
signed and needs no newer macOS than the app declares, the only entitlements are those of
`Release.entitlements`, the licences are in the bundle, and the app starts and is still
running after 20 seconds. So a change that would break the release's app fails the
**Client** workflow first.

Its platform in `pirc-release.json` is `macos-app`, not `macos-arm64`, so no updater takes
it. It is part of the exact asset set: without it no draft is made, and `verify-draft`
downloads and checks it like the rest. If GitHub never assigns the macOS runner, or its job
fails, the draft job does not run, so there is no release without the app. Rerun the failed
jobs of the same run (`gh run rerun <run-id> --failed`): that repeats the native job and
what waits for it. Nothing was attached to a release yet, so there is nothing to clean up.

There is no release-time step for the app. After publishing, open the downloaded zip once
on a Mac (roadmap M11, check M1).

## Native Linux archives

`pirc-v<version>-linux-x86_64.tar.gz` and `pirc-v<version>-linux-arm64.tar.gz` (P62) have the macOS archive's layout and rules: `bin/pirc-gateway`, `bin/pirc-node`, `bin/pirc-updater`, `share/pirc/web`, `docs/`, `LICENSE`, `third-party-notices/` (picked by the same rule), `RELEASE.txt` and `BUILD.json`. `scripts/package-release.ts` builds all three with `--locked`, the release profile, the version check of each binary and `PIRC_INSTALL_KIND=archive`. What differs is what a host needs: glibc 2.36 or newer, Linux bubblewrap for the agent sandbox, Chromium/Chrome at the release's minimum (`chromiumMinimum` in `pirc-release.json`; 131.0.6778.0 now) and optional ffmpeg. The installs these archives serve, and the systemd unit, are in `plans/updates.md` (step 6a).

- **Debian 12 container.** `scripts/release-container-tool.sh` runs `cargo` and `rustc` in `docker.io/library/rust:1.98.1-slim-bookworm`, pinned by digest like `deploy/docker/Containerfile`'s trixie image (the digest is the multi-architecture index, so one line serves amd64 and arm64). Built on Debian 12 (glibc 2.36), the binaries run on Debian 12 and newer and on Ubuntu 24.04 and newer; built on a runner (glibc 2.39) they would not run on Debian 12. Packaging, the smoke test and every run of a built binary stay on the runner, outside the container. To move to a new Rust release or Debian point release, change the `image=` line (with `rust-toolchain.toml` and the workflows' toolchain for a new Rust).
- **glibc ceiling.** `package-release.ts` reads each binary's dynamic symbols (`objdump -T`) and fails when one needs a `GLIBC_` version above 2.36; the smoke test repeats the check on the binaries unpacked from the archive (`bun scripts/release-target.ts glibc <binary>...`). The highest version found is recorded in `BUILD.json`.
- **One Web bundle.** The macOS job builds the Flutter Web bundle once and uploads `pirc-web-v<version>.tar.gz` as the `release-web` artifact. Each Linux job unpacks that archive into its own (`PIRC_RELEASE_WEB_ARCHIVE`), so the Linux jobs need no Flutter, and `diff -r` in the smoke test shows that `share/pirc/web` is the standalone bundle's bytes. A Linux archive's `BUILD.json` records the web archive's name and SHA-256 instead of the Flutter version.
- **Native runners.** `ubuntu-24.04` builds x86_64 and `ubuntu-24.04-arm` builds arm64; there is no emulation. Each job extracts its archive, checks both `--version` outputs, the Web entry files, the notices and the glibc ceiling, runs the binaries on the runner (Ubuntu 24.04, not the Debian 12 container they were built in), and uploads `release-linux-x86_64` or `release-linux-arm64`.
- **Trying the build without a release.** `linux-archives.yml` is a reusable workflow that Release calls with the tagged commit and the macOS job's bundle, and also a workflow of its own. Run by hand it builds the Web bundle first (the `web` job, Flutter on Ubuntu) and then both archives for the commit it runs on, and keeps them as workflow artifacts for seven days. It has read-only permissions and makes or changes no release:

  ```sh
  gh workflow run linux-archives.yml --ref main --repo mozufu/pirc
  gh run watch --repo mozufu/pirc
  ```

  Run it on the release commit's `main` before tagging; it is not one of the checks Release CI requires.

## GitHub Release CI setup (once per repository)

The **Release** workflow builds the existing macOS ARM64 and Web archives plus a
signed Android beta APK. It creates a **draft**, never publishes automatically.
It does not bump versions, create tags, deploy servers or replace an existing
release. All actions/toolchains are pinned. macOS runs use GitHub's
[ARM64 `macos-15` runner](https://docs.github.com/en/actions/reference/runners/github-hosted-runners).

1. Enable GitHub Actions in the repository. Its Actions policy must allow the
   pinned actions in `.github/workflows/release.yml`. The workflow requests
   `contents: write` only for the final draft job and `actions: read` for checking
   the exact commit's tests. If organization policy restricts these permissions,
   a repository/organization administrator must allow them. No personal access
   token is needed in repository secrets.
2. Choose and securely back up a **persistent** Android signing keystore. The
   application ID is `org.mozufu.pirc`; this is beta sideload distribution, not
   Play Store signing or production certification. Use the same key for later
   pirc APKs from 0.11.0 onward; a changed key requires uninstalling the app and can remove its
   local data. Do not generate a fresh key on every run.
3. Add these repository Actions secrets (**Settings → Secrets and variables →
   Actions**), or use the GitHub CLI commands below. Never commit a keystore,
   password, base64 key, `key.properties` or local machine path.

   | Secret                    | Value                                              |
   | ------------------------- | -------------------------------------------------- |
   | `ANDROID_KEYSTORE_BASE64` | Base64 of the chosen keystore, without line breaks |
   | `ANDROID_STORE_PASSWORD`  | Keystore password                                  |
   | `ANDROID_KEY_ALIAS`       | Private key alias                                  |
   | `ANDROID_KEY_PASSWORD`    | Private key password                               |

   From a trusted local terminal with `gh auth login` already complete:

   ```sh
   # Replace the path; the encoded key goes directly to gh, not a file/log.
   base64 < /secure/path/pirc-preview.keystore | tr -d '\r\n' | gh secret set ANDROID_KEYSTORE_BASE64 --repo mozufu/pirc
   # Each command prompts privately; do not put passwords in shell arguments.
   gh secret set ANDROID_STORE_PASSWORD --repo mozufu/pirc
   gh secret set ANDROID_KEY_ALIAS --repo mozufu/pirc
   gh secret set ANDROID_KEY_PASSWORD --repo mozufu/pirc
   ```

4. Run **Actions → Release setup → Run workflow** on `main` (or
   `gh workflow run release-setup.yml --ref main --repo mozufu/pirc`). It decodes
   the key in runner temporary storage, validates both passwords and the private
   key alias, and reports the public signing certificate SHA-256. Compare this
   with the installed/published app's certificate before enabling upgrades.
   Optionally check `smoke` to also build, sign and verify the standard release
   APK on trusted `main`; it uploads no APK, creates no tag/release and publishes
   nothing. Temporary key material is deleted even on failure. Setup does not
   create a release, generate a replacement key or publish secrets.
5. Resolve failures before tagging a release. Missing secrets fail explicitly;
   release CI never silently falls back to a newly generated debug key. Local
   builds keep the debug identity when CI signing variables are not set. The
   setup smoke build does not replace device acceptance.

The original repository's dedicated release key was configured on 2026-10-19;
[Release setup passed](https://github.com/mozufu/pirc/actions/runs/39224437750).
Its public certificate SHA-256 is
`f612b5ff5a6f60155debbaa671e2d0ca9248d75d16f65dc64fcd11f7c99f9d81`.
Release CI signs both Android flavors with this identity; until M14 the published
beta asset is the `standard` flavor. Local builds without CI signing variables
still use the debug key. Forks must configure their own secrets.

## Running the Release workflow

1. Follow checklist steps 1–6 above, including version/build-number increments,
   changelog review and local tests. Push the release commit to `main` **first**.
   Wait for that exact commit's **Check** workflow and **Client** workflow to
   pass. Older green checks or pull-request results do not satisfy this gate.
2. Create a lightweight `v<version>` tag (`vMAJOR.MINOR.PATCH`, with its stage if any) on that tested commit and push the
   tag. This starts **Release**, including Android by default. Do not atomically
   push a new commit and its tag for this CI path: the commit's checks must already
   be green. Release CI requires the tag commit to be in `origin/main`, all
   manifests/locks to agree, and a nonempty dated changelog entry for the version.
3. For an existing lightweight tag, use **Actions → Release → Run workflow** on
   `main`, enter the tag and choose whether to include Android. CLI equivalent:

   ```sh
   gh workflow run release.yml --ref main --repo mozufu/pirc -f tag=v0.11.0-rc.1 -F android=true
   ```

   The Docker images are built too unless you add `-F images=false`
   ([Release files and the draft](#release-files-and-the-draft)).

   The version is an example; choose the actual next reviewed version. Disabling
   Android produces only native/Web assets and does not require signing secrets.
   Do not reuse an existing published version or Android build number.

4. The native job packages only committed source via `scripts/package-release.ts`
   (with the pinned Flutter SDK for the Web bundle)
   and smoke-tests extracted binary versions and the Web bundle's entry files. It then
   builds, packs and smoke-tests the [macOS app](#macos-app). The
   **Linux archives** job (`linux-archives.yml`, [below](#native-linux-archives)) then
   builds the x86_64 and arm64 archives from the Web bundle the macOS job made.
   The Android job runs analysis, the app's default Flutter tests and the
   standard debug JVM tests. It builds signed
   `standard` and `tailscale` release APKs, verifies both manifests, the ML Kit
   reflected constructors, the signing certificate and that the APK holds native
   code for `arm64-v8a` only, and publishes only the standard beta APK until M14.
   The APK is one arm64 build (P70): 64-bit ARM phones only, no 32-bit ARM or x86 (a
   release also leaves out the few plugin libraries for those ABIs), built with
   `--target-platform android-arm64` and `--split-debug-info`. The Dart debug symbols
   (`build/symbols/<flavor>`) are kept as the `release-android-symbols` workflow
   artifact for 90 days, to read a release's Dart stack traces, and are never a
   release asset. The asset keeps the platform `android` in `pirc-release.json`, which
   now means arm64. Final assembly checks the exact asset set and
   hashes the downloaded bytes into `pirc-release.json` and `SHA256SUMS`:
   - `pirc-v<version>-darwin-arm64.tar.gz`
   - `pirc-v<version>-linux-x86_64.tar.gz`
   - `pirc-v<version>-linux-arm64.tar.gz`
   - `pirc-web-v<version>.tar.gz`
   - `pirc-app-v<version>-macos-arm64.zip`
   - `pirc-<version>-beta.apk` (when requested)
   - `pirc-release.json` (see below)
   - `SHA256SUMS` (every asset and `pirc-release.json`)

5. Review the draft's changelog notes, tag commit, assets and signing certificate.
   Publish manually in GitHub after acceptance. Existing drafts/releases are not
   overwritten. A build failure creates no draft; CI artifacts expire after seven
   days. If draft creation/upload or the re-download check fails, the job stops
   and a draft may remain: do not publish it. Inspect it and remove only that
   incomplete **draft** before retrying. Never delete/replace a published release
   to work around a failure; use a new version. If a tag was pushed before its
   checks completed, wait for green checks and rerun; do not move the tag.

Creating workflows is separate from configuring repository secrets. The setup
workflow must succeed in the target repository before the first signed Android
CI release; no signing key is provisioned by committing this documentation.

## Immutable releases

pirc's integrity story (P28) rests on GitHub **immutable releases**: once a release is published, its assets and tag cannot change, and GitHub attaches a signed release attestation. The updater requires the flag; `release-info.ts add-release` refuses a release that does not report `immutable: true`.

**Precondition, checked before the first release and before every dry run.** Confirm all three, and **stop and ask the owner** when any is missing; do not work around it, because the trust model is not built on a feature that is switched off:

1. Immutable releases are enabled for `mozufu/pirc` (P59).
2. They are enabled in the repository the release is built in. The setting is **Settings → General → Releases → Enable release immutability** (repository administrators; also available at organization level). It applies only to releases published after it is on, so a release published earlier stays mutable. Agents do not change repository settings or create repositories: the owner does. The real repository is switched on in M14, before 0.11.0 is published.
3. A test release there receives a release attestation: after publishing it, `gh release verify <tag>` succeeds.

To see what GitHub says about a published release:

```sh
gh api repos/<owner>/<repo>/releases/tags/<tag> --jq '{immutable, draft, prerelease, published_at}'
```

## Release files and the draft

After the final assets exist (the APKs signed), the last Release CI job writes two files beside them and uploads everything to one draft:

- `pirc-release.json` (the release file; format in `plans/updates.md`, "Release information"): version, tag, commit, API version, node protocol, the migration paths of both schemas (`from` lists every schema number the build opens), `rewrites`, `chromiumMinimum`, every asset with its size and SHA-256, and `images`. Facts are read from the committed source, never typed in a workflow: `API_VERSION` (`crates/pirc-gateway/src/capabilities.rs`), `NODE_PROTOCOL_VERSION` (`crates/pirc-protocol/src/lib.rs`), each schema's `SCHEMA_VERSION` and steps (`db/schema.rs`, `store/schema.rs`), and the node's `CHROMIUM_MINIMUM` constant (exactly one under `crates/pirc-node/src`). `rewrites` is empty unless the committed `release/rewrites.json` lists `transcripts` and/or `uploads` for a migration that rewrites those files (P51). `images` is `[]` while no Docker image is built. The file's `url` is always the `mozufu/pirc` release page (P22), also in a test repository.

**API version within a minor line (P71).** A client and a Gateway work together when the client's API version (`X-Pirc-Client`, the release file's `apiVersion`) is one the Gateway serves, whatever their release versions. So the API version does not change within a minor line, and the app can be updated by a patch release without touching the Gateway. The `prepare` job of Release CI therefore checks every version `X.Y.Z` with Z > 0 (a pre-release of one included, such as `0.11.1-rc.1`): it downloads the `pirc-release.json` of the **published** release `vX.Y.0` and refuses to go on when its `apiVersion` differs from the `API_VERSION` this build declares, or when `vX.Y.0` is not published (a draft does not count) or its release file cannot be read. `X.Y.0` and its pre-releases are not checked: they define the line. A change of the API version is a new minor version; older clients then get `426` naming the release to install.

- `SHA256SUMS`: one line for every asset and for `pirc-release.json`; `sha256sum -c SHA256SUMS` checks a download.

The same job validates the release file with `pirc-release-info`, the Rust code the Gateway reads it with, then runs `scripts/release-ci.ts draft` (`verify-draft` repeats only the re-download check on an existing draft, against its own `SHA256SUMS` and `pirc-release.json`):

1. It refuses to continue when a release for the tag already exists, draft or published. Nothing is ever uploaded to an existing release, and nothing in the workflow publishes, edits or replaces one.
2. It creates the **draft** with all files in one `gh release create --draft --verify-tag` call, with `--prerelease` added for a staged version (P56) so that GitHub's flag follows the version.
3. It reads the draft back through the API (it must still be a draft; names, sizes and digests must match the uploaded files), **downloads every asset again** and checks the downloaded bytes against `SHA256SUMS`, against `pirc-release.json` and against the files the build produced. A replaced, missing or extra asset fails the job. The release is offered to the owner to publish only after this passes.

**Images (P47).** From the first release that ships Docker images, the job that builds them writes `dist/ci/images.json`, a list of `{ "name": …, "digest": "sha256:…" }` for every image it built (a built image without a digest is still listed, with no digest). The release file lists the digests, and the job refuses to finish when an image that was built has no valid digest in `pirc-release.json`, both when writing the file and after the re-download. With no `images.json` the check passes and `images` is `[]`.

**Docker images (M10 steps 5b and 5d, M11 step 9).** `0.11.0-dev.2` shipped `ghcr.io/mozufu/pirc-gateway`, `ghcr.io/mozufu/pirc-node` and `ghcr.io/mozufu/pirc-updater` (P67). `0.11.0-alpha.1` added `ghcr.io/mozufu/pirc-web`. All four GHCR packages are public, so Compose can pull them without signing in. A tag push builds the four images from `deploy/docker/Containerfile`. A manual run does the same unless its `images` input is off (`-F images=false`, which leaves `images` at `[]`). With images on:

- **Docker images** builds the four images on native Linux x86_64 and arm64 runners from the tagged commit, the `web` image from the bundle of the `release-web` artifact, runs `deploy/docker/smoke.sh` on the Gateway, Node and Web images (versions, user 10001, the Gateway's health on a fresh volume with secrets as files, the chat node's sandbox ready under the P55 settings and refused under Docker's defaults, the Web files with the headers and caching of the NixOS module) and checks the updater's version, and pushes `<version>-amd64` and `<version>-arm64`.
- **Docker image indexes and digests** joins each image's two architectures into `<version>`, checks that the index holds `linux/amd64` and `linux/arm64`, and writes the index digests to `dist/ci/images.json`.
- **Release files** refuses to start without the four digests, and the draft is not made when an image job failed.
- Images are pushed when they are built, before the draft is reviewed; they are not published with the release. Compose and the updater use the digests from `pirc-release.json`, never a tag.
- For any **new package**, check its visibility and repository link after the first push. If needed, the owner makes it public and links it to `mozufu/pirc`. The four existing packages need no further action.

**Install hygiene.** Release builds install Dart packages with `flutter pub get --enforce-lockfile`, so `pubspec.lock` decides the versions. The release workflow runs no JavaScript install at all: the scripts use only Bun and Node built-ins. If a release build ever needs one, it must be `bun install --frozen-lockfile --ignore-scripts`, with an explicit reason for any package that needs its scripts. Every `uses:` in the release workflows is pinned to a full commit SHA (a local `./…` action is fine); `scripts/test/release-ci.test.ts` fails when one is not, when a `pub get` lacks `--enforce-lockfile`, or when the workflow publishes.

## After publishing: the index, advisories and withdrawals

1. Publish the draft in GitHub, then run `gh release verify <tag>` as the manual check of the release attestation (and `gh release verify-asset <tag> <file>` for a downloaded asset). The updater does not verify the attestation itself (P54).
2. Add the release to the index: `bun scripts/release-info.ts add-release <tag>`. It reads the release from the GitHub API, refuses one that is a draft or not immutable, checks `pirc-release.json` against GitHub's digest and the whole resulting index with the Gateway's validator, and writes nothing when anything fails. Run `bun scripts/release-info.ts check` before pushing the index commit (P45), review the diff, and push to `main` under P11. CI holds no permission to push to `main`. Until the index lists a version, it is not offered; the waiting period (48 hours, 24 for a security fix) counts from `published_at`. A release is a security fix for an installation when it fixes an active `security` advisory for something that installation runs, so name every affected component in the advisory. Where `pirc-updater` installs updates, `node` counts whether or not a coding node is connected. `app-web` shortens the wait only for a Compose install with the `web` service, which serves the Web app; a native or Nix install that serves the bundle itself keeps 48 hours unless the advisory names another component it runs.
3. **Add an advisory** (`add-advisory`, see the comment at the top of `scripts/release-info.ts`) when users of a published version need to know something without a new version: a security or compatibility problem, a bug with a workaround, or a host Chromium that has a known exploited bug (`security`, component `node`, `action: workaround`, `affected` covering every supported version). Say what is affected and what to do, never how to exploit it. A mistaken advisory is retracted (`retract-advisory <id>`), never deleted. Advisories and withdrawals take effect at each Gateway's next check.

### Withdrawing a release

`bun scripts/release-info.ts withdraw <version>` marks the version `withdrawn` in the index; a withdrawn version is never offered, and an update to it that has not started draining stops (plans/updates.md, step 6). Check the index and push it like any other index change. Do this for a release that was published by mistake or turned out to be bad, and say why in an advisory when users who installed it should act.

A release published by mistake is **withdrawn, never edited**: do not delete the release, move its tag, replace an asset or change its notes. Immutability forbids it, and a tool that could would defeat the checks that rely on it. The fix is a new version.

## Dry run in the repository

The dry run uses `mozufu/pirc` itself (P59); the owner enables immutable releases there, agents do not. `v0.11.0-dev.1` was published as a pre-release before immutable releases were on and covers the build, the signed APK, the release file, the draft and the **Re-download** step. The pipeline is accepted when all of the following hold (M10A "Done when"):

- [x] Precondition: immutable releases are enabled for `mozufu/pirc`. Done (checked 2026-12-14).
- [x] The workflow ran for a pre-release version (`v0.11.0-dev.1`, a lightweight tag on a `main` commit that passed its checks) and produced a draft with the assets, `pirc-release.json` (with `images: []`) and `SHA256SUMS`; the **Re-download** step passed.
- [x] The workflow ran for `0.11.0-dev.2` with immutable releases on. Before publishing, a replaced draft asset is caught: replace one asset with another file (`gh release upload <tag> <file> --clobber`; allowed only while it is a draft), then from the tagged checkout run `GITHUB_REPOSITORY=mozufu/pirc RELEASE_TAG=<tag> RELEASE_ANDROID=<true|false> bun scripts/release-ci.ts verify-draft` (or, where downloading the assets is slow, `gh workflow run release-verify-draft.yml --ref main -f tag=<tag>`, which runs the same check on a runner); it must fail naming the asset. Delete that draft and the tag, push the tag again and let the workflow make a fresh draft (the unit tests also cover this path with a fake API). Done 2026-12-14/15: `verify-draft` caught the replaced `pirc-web-v0.11.0-dev.2.tar.gz` (run 49375188519); the fresh draft, built with the Docker images (P67, run 49520456164), passed the check (run 49529533316).
- [x] Publishing the draft gives an **immutable pre-release**, and `gh release verify <tag>` succeeds. Done 2026-12-15 (published 11:34 UTC, `immutable: true`).
- [x] `add-release v0.11.0-dev.2` adds it to the index (`prerelease: true`, offered only with **Also offer pre-releases** on), and `add-release v0.11.0-dev.1` is refused because that release is mutable. Done 2026-12-15 (`release/index.json` commit `0caa0ed6`); `v0.11.0-dev.1` was refused (`immutable=false`).
- [x] `release-info.ts check` and each edit command refuse an invalid index and write nothing. Done 2026-12-15 on an index with an empty `summary.en`: `check`, `withdraw`, `add-advisory`, `retract-advisory` and `add-release` each exited with the validator's error and left the file unchanged.
- [x] After `withdraw 0.11.0-dev.2`, a Gateway with **Also offer pre-releases** on no longer offers that version at its next check. Done 2026-12-15 against a copy of the index: a Gateway reporting `0.11.0-dev.1`, its GitHub requests sent to a local relay (`PIRC_UPDATES_GITHUB_BASE`) that served the index copy and passed the release and `pirc-release.json` through from GitHub, offered `0.11.0-dev.2` with pre-releases on; after `withdraw 0.11.0-dev.2` on the copy, **Check now** offered nothing. The published index still lists `0.11.0-dev.2` as supported.
