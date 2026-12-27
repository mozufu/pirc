# 47 Code without a user is removed

Status: ready-for-agent

Blocked by: 46

Decision: P104. Remove only what is named here, after `git grep` shows no use.

## 1. Seven product files (1,243 lines) that only their tests use

**Now.** Six in `pirc_render`, and `CanvasFontMetricsFont.kt`.

**Evidence.** **reported, read only**.

**Want.** Removed with their tests.

**Done when.** Build and tests pass.

## 2. Three Dart packages nobody imports

**Now.** `cupertino_icons` in the app, `async` in `pirc_client`, `csslib` in
`pirc_render_document`.

**Evidence.** **reported, read only**.

**Want.** Removed.

**Done when.** `flutter pub get` and the builds.

## 3. Four prompt files under `prompts/memory` are in no program

**Evidence.** **reported, read only**.

**Want.** Removed.

**Done when.** Build.

## 4. Test cases no test reads

**Now.** Of 151 mobile parity cases 39 are read, and of 79 renderer captures 6. Count
again before removing the rest.

**Want.** Removed, and the document says what is left.

**Done when.** Tests pass.

## 5. "Allow pots to express proactively" does nothing

**Now.** P76: expressions chosen by pots are not built yet.

**Evidence.** **reported, read only**.

**Want.** The switch is hidden until they are.

**Done when.** A widget test.

## Out of scope

- `document_frame` and its helpers: P75 item 1 keeps them for a later version.
