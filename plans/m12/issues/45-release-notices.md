# 45 Releases carry the notices of everything inside

Status: ready-for-agent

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
