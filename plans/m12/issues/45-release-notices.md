# 45 Releases carry the notices of everything inside

Status: resolved

Blocked by: none

Decision: P104: the release makes the full list by itself.

## 1. About 25 crates have no licence text in the archives

**Now.** `yaml-rust2` names its files in a way `scripts/release-notices.ts` does not
accept; 23 MIT crates (oxc, rquickjs-core and others) ship none.

**Evidence.** **reported, reproduced twice**.

**Want.** All licence files are found by their real names. For the others the standard
text with the crate's copyright line is added from its metadata. A missing one fails the
release check.

**Done when.** The check covers the three targets, the images and the Nix package.

## 2. Four sources of ported code are not named

**Now.** Mermaid, cose-base with layout-base, croner and pi-ai.

**Evidence.** **reported, reproduced**.

**Want.** A notice file for ported code, shipped with the server archives and shown in
the app's licence page.

**Done when.** The release check looks for it.

## 3. Design screenshots take over 40% of each server archive

**Evidence.** **reported, read only**.

**Want.** They are left out.

**Done when.** The archive's file list in the check.

## Comments

1. The old collector produced 332 directories for 364 external packages.
   Both `yaml-rust2` licences and the MIT texts for `oxc` and `rquickjs-core`
   were missing. The offline collector checks the lockfile, retains nested
   notices, reads `license-file` and recognises the terms in `r-efi`'s
   `AUTHORS`. For missing MIT texts it uses upstream copyright lines keyed
   by the published revision, then manifest authors. Missing attribution or
   unsupported terms stop packaging. Both the real Cargo vendor tree and a
   local copy arranged like the pinned Nix vendor tree passed for all 364.
   Removing or changing a licence failed verification. The release checks
   the installed files in all three native archives and Rust images. Both
   Nix roles also check the installed inventory.
2. The app licence page and native archives share `PORTED-NOTICES.txt`,
   including Mermaid, cose-base, layout-base, croner and pi-ai. The app
   registration test failed without the text, then passed. A test APK
   missing the notice used to pass and now fails, as does a changed copy.
   The production Flutter Web build contained identical bytes. The Web
   image and Nix Web build check this asset too.

   The title generator names oh-my-pi. The origin of the earlier memory
   extension is unconfirmed; the notice identifies a possible source by
   its ledger format. Some upstream revisions were unavailable (KaTeX,
   oh-my-pi, the memory extension and Chromium). The owner should confirm
   the sources of the Pi todo, background-task and agent-team extensions.

3. Reproduced by staging the documentation and listing the tarball: 204
   screenshot files. The new test failed before filtering. The resulting
   list has none, retains deployment and design documentation, and the
   release checks the actual tar listing before checksums. The proportion
   of a complete compressed server archive was not measured.

Local macOS: 313 script tests and TypeScript passed. App analysis, formatting,
licence, settings and UI gate tests passed. No native release, APK, image,
Nix build or CI run; the corresponding package checks still need CI.

4. Later: the first memory feature came from `pi-observational-memory` (MIT). Of the
   170 longer lines of its prompts, 169 are the same as that project's at its revision
   of 2026-09-23, and the notice now says so. The todo, background-task and agent-team
   features share no code with the examples of Pi or with ten published extensions of
   the same kind (2026-12-29: only imports, common idioms and "No background tasks."),
   and a code search found no other project with their messages. Their author does not
   remember a source, so the notice names none. If one turns up, it is added.
