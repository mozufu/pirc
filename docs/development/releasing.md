# Versioning and releases

## One product version

The root `package.json` is the product version authority. Gateway, chat, node, web, the Flutter Android app, and Nix packages share its SemVer version. Rust binaries read the Cargo workspace version; the web manifest, Cargo workspace/lockfile, and Flutter app manifest are synchronized by `bun run version:bump <version>`. The Flutter app's `apps/app/pubspec.yaml` is the sole Android version metadata source: its SemVer must match the product version, and its `+<build>` number is the Android `versionCode`, incremented once for every product release whether or not that release includes an APK. Never reuse a published version or Android build number.

Only release commits bump versions. Normal feature/fix commits update `CHANGELOG.md` under **Unreleased** when they affect users. Document impact and migration, not an exhaustive git log. Do not fabricate historical releases.

| Change                                               | Before 1.0                       | From 1.0                |
| ---------------------------------------------------- | -------------------------------- | ----------------------- |
| Compatible fixes, security fixes, small improvements | PATCH                            | PATCH                   |
| New functionality                                    | MINOR                            | MINOR                   |
| Breaking changes or required migration               | MINOR + explicit migration notes | MAJOR + migration notes |
| Docs/tests/internal refactors only                   | No release required              | No release required     |

Use stable `MAJOR.MINOR.PATCH` versions and annotated `vMAJOR.MINOR.PATCH` tags. The helper deliberately does not support prereleases yet. A batch uses the highest required bump. Conventional Commits help identify changes, but release notes are reviewed by a human/agent, not copied automatically from commit subjects. Start 1.0 when ready to promise a stable compatibility contract.

## Independent compatibility counters

- `NODE_PROTOCOL_VERSION` changes only for incompatible gateway/node transport changes. Such upgrades require all nodes and the gateway to move together.
- SQLite schemas keep their own version numbers (`user_version`), and each schema change moves one of them up by one (see [Schema migrations](#schema-migrations)). A product version does not imply rollback compatibility; back up state before upgrades.
- Android `versionCode` is an install/update counter, not SemVer.

## Schema migrations

The Gateway database (`crates/pirc-gateway/src/db/schema.rs`) and the node store (`crates/pirc-node/src/store/schema.rs`) each describe their schema for the runner in `crates/pirc-migrations`: the `user_version` the build writes (`SCHEMA_VERSION`), the SQL of a new database, and numbered steps, each from one version to the next. Opening a database creates it, steps it up one transaction per step, or refuses it: a schema newer than the build (there is no step down), one older than the oldest step, or tables without a version. A step that fails leaves the database at the version before it.

**Until 0.11.0** pirc starts from fresh state (P5). The steps that exist today (the Gateway's from 1121, the node's from 2102) only carry unreleased development databases forward.

**At 0.11.0 the steps collapse into one baseline per database (P50):**

1. Before changing anything, record each database's fixture as it is (see [Recording the fixtures](#recording-the-fixtures)) to `fixtures/schema/gateway/before-baseline.sql` and `fixtures/schema/node/before-baseline.sql`.
2. Append the SQL of every step file, in step order, to the end of the last file of the new-database SQL (the Gateway's `fresh` list ends with its step files; the node's `SCHEMA` already includes `pot_gate.sql` and `pot_browser.sql`). Append the text as it is: SQLite keeps the text of each `CREATE` statement, and the fixture check compares that text, so rewriting a `CREATE TABLE` by hand makes the baseline differ from the databases the steps built. Keep `SCHEMA_VERSION`.
3. Delete the step files, their version constants, their `Step` entries (leaving `steps: &[]`, and the Gateway's `fresh: &[SCHEMA]`), and every test that builds an old development schema: in `db/tests/fixtures.rs` and `store/tests/fixtures.rs` the `OLDEST_ROWS` constant, `the_steps_run_from_the_oldest_schema_without_a_gap` and the synthetic step-up test, and the per-step tests in `db/tests.rs` and `store/tests.rs`.
4. Run `recorded_release_fixtures_step_up_to_the_current_schema` for both databases: it compares each `before-baseline.sql` with a new database of the baseline. Then delete the two `before-baseline.sql` files, record the 0.11.0 fixtures, and change the paragraph above to say that 0.11.0 is the baseline.

A database below the baseline is then refused as one from an earlier release, which tells the user to start fresh. That is right only for 0.10.x and earlier.

**After 0.11.0, every schema change** to either database (P24):

1. Adds a step file, a `Step { from: <previous version>, sql }` at the end of `steps`, and the same SQL at the end of the new-database SQL (the Gateway appends the step file to `fresh`; the node adds it to the end of `SCHEMA`), and raises `SCHEMA_VERSION` by one. The new-database SQL runs the step's own text, so the two schemas match to the letter. A change never edits a released step or the baseline.
2. Is forward only. A build refuses a database newer than its own schema, so a rollback restores the snapshot taken before the update.
3. Leaves transactions to the runner. The step's SQL does not begin or commit a transaction and does not set `user_version`. The runner turns foreign keys off for the step, so a table is rebuilt the way SQLite documents it (create `<table>_next`, copy the rows, drop the table, rename `<table>_next`) without deleting rows through `ON DELETE CASCADE`. It fails the step if `PRAGMA foreign_key_check` then finds more rows without their parent than before the step.
4. Passes `recorded_release_fixtures_step_up_to_the_current_schema` for each database against every recorded fixture. The stepped-up database must have the same schema as a new one, pass SQLite's integrity and foreign-key checks, keep every table, and keep each table's rows and their values in the columns the fixture had (new rowids and new columns do not count), and no `AUTOINCREMENT` counter may go down. A step that rewrites or deletes rows on purpose, or drops a table, names the table in `REWRITTEN` in that test file and adds a test of its own for what it changes.
5. Extends `db/tests/fixture_rows.sql` or `store/tests/fixture_rows.sql` when it adds a table or column whose rows the next release's fixture should keep. The rows must fit the current schema; `record_the_current_schema_fixture` checks that on every test run.

A release file's `schema.<component>.from` lists every version the build opens, from its oldest step to `SCHEMA_VERSION`. Dropping old steps (raising the oldest version) ends updates from those versions. Name the release they must update through first in the changelog, change the message for a database below the oldest step (`Error::Older` in each `schema.rs`) from "start fresh" to that release, and delete the fixtures whose `user_version` is below the new oldest step.

### Recording the fixtures

A fixture is a database written down as SQL text (`pirc_migrations::fixture::dump`), built from a new database and the made-up rows in `fixture_rows.sql`, never from a real installation. Every release from 0.11.0 on records both: `fixtures/schema/gateway/<version>.sql` and `fixtures/schema/node/<version>.sql`, with `<version>` the release's version. Run from the repository root, on the release tree after the version bump (release checklist step 3):

```sh
PIRC_RECORD_GATEWAY_FIXTURE="$PWD/fixtures/schema/gateway/<version>.sql" cargo test --locked -p pirc-gateway --bins db::tests::fixtures::record_the_current_schema_fixture -- --exact
PIRC_RECORD_NODE_FIXTURE="$PWD/fixtures/schema/node/<version>.sql" cargo test --locked -p pirc-node --lib store::tests::fixtures::record_the_current_schema_fixture -- --exact
```

Check that each command reports `1 passed` and wrote its file, and commit the fixtures with the release. The test creates the folder if needed and refuses to overwrite a file: a recorded fixture is never changed afterwards.

## Release checklist

1. Confirm the target repository/branch, clean working tree, release scope, and available platform validation. Check remote tags/releases first.
2. Review **Unreleased**, move its entries to `## [<version>] - YYYY-MM-DD`, and leave an empty Unreleased section. Include breaking changes, migration instructions, security notes, and known limits. Do not backdate a release or describe unverified platform builds as tested.
3. Run `bun run version:bump <version>`, then `bun install --lockfile-only`, `cargo update --workspace` (the Rust workspace in `crates/` shares the version) and `bun run version:check`. The helper also increments the Flutter manifest's Android build number and updates the app's displayed version. Review the diff: dependency resolutions must not change merely to release. The version lines in `Cargo.lock` change the vendored dependency set, so refresh `cargoHash` in `nix/package.nix` too (build `.#pirc-gateway.cargoDeps` and take the hash it reports); CI's Nix job fails until it matches. From 0.11.0 on, record the schema fixtures now ([Recording the fixtures](#recording-the-fixtures)).
4. Run `bun run check`. For Nix changes run `nixfmt --check nix/package.nix` and syntax/evaluation checks as available. If publishing an APK, run the Flutter analysis and Android JVM tests, build the `standard` and `tailscale` release APKs, and use the established signing identity; never substitute a debug APK for a signed release. Geometry-dependent Flutter widget tests require Arial/Menlo and are not run by the Linux Client workflow; validate those on macOS when they are in scope.
5. Review and commit only release-owned changes with `chore(repo/release): release v<version>`.
6. Build/package only from the committed, clean tree. For local macOS ARM64 assets, install a native Rust toolchain and Apple command-line tools, set `PIRC_RELEASE_CARGO` to cargo's absolute path, set `PIRC_RELEASE_FLUTTER` to the pinned Flutter 3.44.4 SDK's `flutter` executable (absolute path; the commit the Client workflow checks out), then run `bun scripts/package-release.ts` (requires Python 3). It exports the committed tree with `git archive`, resolves the Dart workspace from `pubspec.lock` (`flutter pub get --enforce-lockfile`), builds the Web bundle with `apps/app/tool/build_web.sh` and rebuilds the native binaries in a fresh directory, checks versions and native dependencies, then writes archives/checksums under ignored `dist/releases/`. `BUILD.json` records the commit, Rust/Cargo/Bun/Flutter versions, binary byte counts and commit epoch; tar/gzip metadata is normalized. This does not promise byte-identical compiler output across hosts. Inspect archive contents and smoke-test extracted binaries. Never include local config, state, credentials, or host-specific deployment notes.
7. Push the release commit to `main` without force, then wait for that exact commit’s **Check** and **Client** workflows to pass. Only then create and push its annotated `v<version>` tag; this starts Release CI. If the remote moved, reconcile and test again before tagging. Do not push a new commit and its tag together: Release CI requires completed checks.
8. Review the **draft** created by Release CI. For a manual release, create a draft for the existing tag (`--verify-tag`) with the reviewed changelog entry and intended assets. Verify asset names, checksums, tag commit and release notes, then publish. Do not silently replace published assets/tags; corrections get a new release.
9. Verify the public release URL and uploaded assets; report any skipped platforms/checks. Publishing a release does not deploy it to running hosts.

## Native macOS archive

The native archive includes two executables (`pirc-gateway`, `pirc-node`), web static files, documentation, the project’s AGPL-3.0-only `LICENSE` and third-party notices from locked Cargo dependencies and the Flutter Web build (its `NOTICES` and the mirrored fonts' license). The standalone web archive also includes `LICENSE` alongside its separate third-party notices. Nix packages install the project license under `share/licenses/`. Chat is `pirc-node chat`. There are no launch wrappers, Playwright runtime package, Bun/Node runtime or JS sidecar. Bun runs only the release and check scripts; the web assets are the Flutter Web build of `apps/app`. Embedded browser scripts retain their Apache notices. Chromium is **not** bundled: install a compatible Chromium/Chrome separately and configure `PIRC_BROWSER_EXECUTABLE`; optional recording needs ffmpeg. The built-in macOS sandbox uses `/usr/bin/sandbox-exec`. The gateway requires the usual authenticated reverse proxy; web assets are served by that proxy (not embedded by the gateway).

These local binaries are not Developer ID signed or notarized. They are macOS ARM64 artifacts only, not Linux/x86_64 builds or an Android APK. Source archives remain available from GitHub, and Nix packaging remains supported. Read [deployment documentation](../deploy/README.md) and [upgrades](../deploy/upgrades.md) before running them.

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
   base64 < /secure/path/pirc-preview.keystore | tr -d '\r\n' | gh secret set ANDROID_KEYSTORE_BASE64 --repo iceice666/pirc
   # Each command prompts privately; do not put passwords in shell arguments.
   gh secret set ANDROID_STORE_PASSWORD --repo iceice666/pirc
   gh secret set ANDROID_KEY_ALIAS --repo iceice666/pirc
   gh secret set ANDROID_KEY_PASSWORD --repo iceice666/pirc
   ```

4. Run **Actions → Release setup → Run workflow** on `main` (or
   `gh workflow run release-setup.yml --ref main --repo iceice666/pirc`). It decodes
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
[Release setup passed](https://github.com/iceice666/pirc/actions/runs/39224437750).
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
2. Create an annotated `vMAJOR.MINOR.PATCH` tag on that tested commit and push the
   tag. This starts **Release**, including Android by default. Do not atomically
   push a new commit and its tag for this CI path: the commit's checks must already
   be green. Release CI requires the tag commit to be in `origin/main`, all
   manifests/locks to agree, and a nonempty dated changelog entry for the version.
3. For an existing annotated tag, use **Actions → Release → Run workflow** on
   `main`, enter the tag and choose whether to include Android. CLI equivalent:

   ```sh
   gh workflow run release.yml --ref main --repo iceice666/pirc -f tag=v0.8.0 -F android=true
   ```

   The version is an example; choose the actual next reviewed version. Disabling
   Android produces only native/Web assets and does not require signing secrets.
   Do not reuse an existing published version or Android build number.

4. The native job packages only committed source via `scripts/package-release.ts`
   (with the pinned Flutter SDK for the Web bundle)
   and smoke-tests extracted binary versions and the Web bundle's entry files. The Android job uses Flutter 3.44.4,
   analysis, macOS font-dependent Flutter tests, JVM tests, builds signed
   `standard` and `tailscale` release APKs, verifies both manifests, the ML Kit
   reflected constructors and the signing certificate, and publishes only the
   standard beta APK until M14. Final assembly checks the exact asset set and
   hashes the downloaded bytes into a single `SHA256SUMS`:
   - `pirc-v<version>-darwin-arm64.tar.gz`
   - `pirc-web-v<version>.tar.gz`
   - `pirc-<version>-beta.apk` (when requested)
   - `SHA256SUMS`

5. Review the draft's changelog notes, tag commit, assets and signing certificate.
   Publish manually in GitHub after acceptance. Existing drafts/releases are not
   overwritten. A build failure creates no draft; CI artifacts expire after seven
   days. If draft creation/upload is interrupted, inspect and remove only that
   incomplete **draft** before retrying. Never delete/replace a published release
   to work around a failure; use a new version. If a tag was pushed before its
   checks completed, wait for green checks and rerun; do not move the tag.

Creating workflows is separate from configuring repository secrets. The setup
workflow must succeed in the target repository before the first signed Android
CI release; no signing key is provisioned by committing this documentation.
